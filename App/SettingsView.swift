import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Studio Settings Navigation

extension StudioViewModel {
    var hasChangedGeneralDefaults: Bool {
        generalPrefs != .defaultInstance || onboardingPrefs != .defaultInstance || launchAtLogin
    }

    func openSettings(_ page: SettingsPage? = nil) {
        if let page {
            settingsPage = page
        }
        isSettingsPresented = true
    }

    func closeSettings() {
        isSettingsPresented = false
    }

    func restoreGeneralDefaults() {
        if launchAtLogin {
            setLaunchAtLogin(false)
        }
        generalPrefs = .defaultInstance
        onboardingPrefs = .defaultInstance
        onboardingPrefs.saveToDefaults()
        saveGeneralPrefs()
        showToast("Restored General settings to defaults")
    }
}

// MARK: - T3 Code-style Settings Overlay

struct SettingsOverlayView: View {
    @ObservedObject var model: StudioViewModel

    @State private var query = ""
    @State private var activeResultIndex = 0
    @State private var focusTarget: SettingsFocusTarget?
    @State private var highlightedID: String?
    @State private var keyMonitor: Any?
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [SettingsSearchItem] {
        SettingsSearchIndex.search(query).filter { item in
            switch item.id {
            case "about-update-available":
                if case .available = model.updateState { return true }
                return false
            case "security-authorize-claude":
                return model.fetchPreferences.effectiveClaudeOAuth
            case "menu-bar-icon":
                return model.menuBarPrefs.style.usesAppIcon
            case "menu-bar-pace-indicator-mode", "menu-bar-pace-accounts":
                return model.menuBarPrefs.style.isMultiAccountPace
            case "menu-bar-pinned-account":
                return !model.menuBarPrefs.style.showsAllAccounts
            case "alerts-provider-overrides":
                return !model.allProviders.isEmpty
            default:
                return true
            }
        }
    }

    var body: some View {
        ZStack {
            SettingsTheme.scrim
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.closeSettings() }

            panel
                .frame(maxWidth: 1280, maxHeight: 960)
                .padding(.horizontal, 28)
                .padding(.top, 46)
                .padding(.bottom, 26)
        }
        .environment(\.settingsHighlightedID, highlightedID)
        .tint(SettingsTheme.primary)
        .foregroundStyle(SettingsTheme.foreground)
        .onAppear { installKeyMonitor() }
        .onDisappear { removeKeyMonitor() }
        .onExitCommand { handleEscape() }
    }

    private var panel: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 240)

            VStack(spacing: 0) {
                header
                pageHost
            }
        }
        .background(SettingsTheme.background)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(SettingsTheme.border.opacity(0.9), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.28), radius: 36, y: 16)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    Group {
                        if trimmedQuery.isEmpty {
                            navList
                        } else {
                            searchResults
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 12)
                }
                .onChange(of: activeResultIndex) { _, index in
                    guard trimmedQuery.isEmpty == false, results.indices.contains(index) else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo("search-\(results[index].id)", anchor: .center)
                    }
                }
            }

            SettingsTheme.border.frame(height: 1)
            sidebarFooter
        }
        .background(SettingsTheme.sidebar)
        .overlay(alignment: .trailing) {
            SettingsTheme.border.frame(width: 1)
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(searchFocused ? SettingsTheme.foreground.opacity(0.75) : SettingsTheme.muted)

            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(SettingsTheme.foreground)
                .focused($searchFocused)

            if query.isEmpty {
                Text("/")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(SettingsTheme.muted)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(SettingsTheme.card.opacity(0.65), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(SettingsTheme.border.opacity(0.75), lineWidth: 0.75)
                    }
            } else {
                Button {
                    clearSearch()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(SettingsTheme.muted)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(searchFocused ? SettingsTheme.card : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            if searchFocused {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SettingsTheme.primary.opacity(0.55), lineWidth: 1.5)
            }
        }
        .onChange(of: query) { _, _ in
            activeResultIndex = 0
        }
    }

    private var navList: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(SettingsNavGroup.all.enumerated()), id: \.element.id) { index, group in
                // A headingless group after a titled section (About) reads as part of the
                // previous group unless it is visually detached from it.
                if index > 0, group.heading == nil {
                    SettingsTheme.divider
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                }
                VStack(alignment: .leading, spacing: 4) {
                    if let heading = group.heading {
                        Text(heading)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(SettingsTheme.muted.opacity(0.85))
                            .padding(.horizontal, 8)
                            .padding(.top, 2)
                            .padding(.bottom, 1)
                    }
                    ForEach(group.pages) { page in
                        navRow(page)
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private func navRow(_ page: SettingsPage) -> some View {
        let active = model.settingsPage == page
        return SettingsHoverButton(
            action: { selectPage(page) },
            content: { hovering in
                HStack(spacing: 8) {
                    Image(systemName: page.symbol)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(active ? SettingsTheme.foreground : SettingsTheme.muted)
                        .frame(width: 16)
                    Text(page.title)
                        .font(.system(size: 13, weight: active ? .medium : .regular))
                        .foregroundStyle(active ? SettingsTheme.foreground : SettingsTheme.foreground.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background(
                    active ? SettingsTheme.navActive : (hovering ? SettingsTheme.rowHover : Color.clear),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        )
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var searchResults: some View {
        VStack(alignment: .leading, spacing: 2) {
            if results.isEmpty {
                Text("No settings found")
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsTheme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, item in
                    let active = index == activeResultIndex
                    SettingsHoverButton(
                        action: { jump(to: item) },
                        content: { hovering in
                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: item.page.symbol)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(active ? SettingsTheme.foreground.opacity(0.8) : SettingsTheme.muted)
                                    .frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: active ? .medium : .regular))
                                        .foregroundStyle(SettingsTheme.foreground)
                                        .lineLimit(1)
                                    Text(item.page.title)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(SettingsTheme.muted.opacity(0.85))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(minHeight: 42)
                            .background(
                                active ? SettingsTheme.navActive : (hovering ? SettingsTheme.rowHover : Color.clear),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    )
                    .id("search-\(item.id)")
                    .onHover { inside in
                        if inside && activeResultIndex != index {
                            activeResultIndex = index
                        }
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private var sidebarFooter: some View {
        HStack(spacing: 8) {
            BrandMark(size: 22)
            Text("AgentPace")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(SettingsTheme.foreground)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Settings")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(SettingsTheme.muted)
                Text("/")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(SettingsTheme.faint)
                Text(model.settingsPage.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(SettingsTheme.foreground)
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            if model.settingsPage == .general {
                T3Button(
                    title: "Restore defaults",
                    systemImage: "arrow.counterclockwise",
                    kind: .ghost,
                    size: .xs
                ) {
                    model.restoreGeneralDefaults()
                }
                .disabled(!model.hasChangedGeneralDefaults)
                .help("Reset General settings to their defaults")
            }

            T3IconButton(systemImage: "xmark", label: "Close (Esc)", size: 28, iconSize: 11.5) {
                model.closeSettings()
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .frame(height: 48)
        .overlay(alignment: .bottom) {
            SettingsTheme.border.frame(height: 1)
        }
    }

    @ViewBuilder
    private var pageHost: some View {
        Group {
            switch model.settingsPage {
            case .general:
                GeneralSettingsPage(model: model, focusTarget: focusTarget)
            case .appearance:
                AppearanceSettingsPage(model: model, focusTarget: focusTarget)
            case .menuBar:
                MenuBarSettingsPage(model: model, focusTarget: focusTarget)
            case .alerts:
                AlertsSettingsPage(model: model, focusTarget: focusTarget)
            case .sync:
                SyncSettingsPage(model: model, focusTarget: focusTarget)
            case .security:
                SecuritySettingsPage(model: model, focusTarget: focusTarget)
            case .about:
                AboutSettingsPage(model: model, focusTarget: focusTarget)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SettingsTheme.background)
    }

    // MARK: Interaction

    private func selectPage(_ page: SettingsPage) {
        guard model.settingsPage != page else { return }
        focusTarget = nil
        highlightedID = nil
        model.settingsPage = page
    }

    private func jump(to item: SettingsSearchItem) {
        query = ""
        activeResultIndex = 0
        searchFocused = false
        highlightedID = nil
        model.settingsPage = item.page
        let target = SettingsFocusTarget(id: item.targetID)
        focusTarget = target
        withAnimation(.easeOut(duration: 0.15)) {
            highlightedID = item.targetID
        }
        let nonce = target.nonce
        let targetID = item.targetID
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7) {
            guard focusTarget?.nonce == nonce, highlightedID == targetID else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                highlightedID = nil
            }
        }
    }

    private func clearSearch() {
        query = ""
        activeResultIndex = 0
        searchFocused = true
    }

    private func handleEscape() {
        if !query.isEmpty {
            query = ""
            activeResultIndex = 0
        } else {
            model.closeSettings()
        }
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleKey(event)
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let editing = NSApp.keyWindow?.firstResponder is NSTextView

        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
            searchFocused = true
            return nil
        }

        if event.keyCode == 53 {
            if searchFocused || editing {
                if !query.isEmpty {
                    query = ""
                    activeResultIndex = 0
                    return nil
                }
                searchFocused = false
                model.closeSettings()
                return nil
            }
            if let keyWindow = NSApp.keyWindow, keyWindow !== NSApp.mainWindow {
                return event
            }
            model.closeSettings()
            return nil
        }

        if !editing && flags.isEmpty, event.characters == "/" {
            searchFocused = true
            return nil
        }

        if searchFocused || editing {
            switch event.keyCode {
            case 125:
                if !results.isEmpty {
                    activeResultIndex = (activeResultIndex + 1) % results.count
                    return nil
                }
            case 126:
                if !results.isEmpty {
                    activeResultIndex = (activeResultIndex - 1 + results.count) % results.count
                    return nil
                }
            case 36, 76:
                if results.indices.contains(activeResultIndex) {
                    jump(to: results[activeResultIndex])
                    return nil
                }
            default:
                break
            }
        }

        return event
    }
}

/// A plain button with hover tracking, used by sidebar rows and search results.
struct SettingsHoverButton<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            content(hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - General

struct GeneralSettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?

    private var onboardingTitle: String {
        switch model.onboarding.status {
        case .notStarted: return "Guided setup"
        case .inProgress: return "Guided setup in progress"
        case .skipped: return "Guided setup skipped"
        case .completed: return "Guided setup complete"
        }
    }

    private var onboardingActionTitle: String {
        switch model.onboarding.status {
        case .notStarted: return "Start Guide"
        case .inProgress, .skipped: return "Resume Guide"
        case .completed: return "Replay Guide"
        }
    }

    var body: some View {
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("Setup guide") {
                SettingsRow(
                    title: onboardingTitle,
                    description: model.onboardingStatusSummary,
                    targetID: "general-setup"
                ) {
                    HStack(spacing: 8) {
                        if model.onboardingPrefs.hidesSidebarResumeCard &&
                            (model.onboarding.status == .inProgress || model.onboarding.status == .skipped) {
                            T3Button(title: "Show in Sidebar", kind: .outline, size: .sm) {
                                model.showOnboardingResumeCard()
                            }
                            .help("Show the setup guide reminder in the sidebar again")
                            .accessibilityIdentifier("onboarding-show-sidebar")
                        }
                        T3Button(title: onboardingActionTitle, kind: .outline, size: .sm) {
                            if model.onboarding.status == .completed {
                                model.replayOnboarding()
                            } else {
                                model.presentOnboarding()
                            }
                        }
                        .accessibilityIdentifier("onboarding-general-action")
                    }
                }
            }

            SettingsSection("Startup & updates") {
                SettingsRow(
                    title: "Start AgentPace at login",
                    description: "Open AgentPace automatically when you sign in to this Mac.",
                    targetID: "general-login"
                ) {
                    T3Switch(isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Check for updates automatically",
                    description: "Check GitHub on launch and once a day so the update button beside Settings can highlight when a new build is ready. Off by default.",
                    targetID: "general-auto-update"
                ) {
                    T3Switch(isOn: Binding(
                        get: { model.generalPrefs.autoCheckUpdates },
                        set: { enabled in
                            model.generalPrefs.autoCheckUpdates = enabled
                            model.saveGeneralPrefs(reinstallAgentIfActive: false)
                            if enabled {
                                Task { await model.runAutomaticUpdateCheck(ignoreThrottle: true) }
                            }
                        }
                    ))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Codex public reset signals",
                    description: "Show public Codex reset forecasts, Tibo announcements, and service status from codex-reset.com in Studio. Off by default; sends no account data.",
                    targetID: "general-codex-public-signals"
                ) {
                    T3Switch(isOn: Binding(
                        get: { model.generalPrefs.codexPublicResetSignalsEnabled },
                        set: { enabled in
                            model.setCodexPublicResetSignalsEnabled(enabled)
                        }
                    ))
                }
            }

            SettingsSection("Preferences") {
                SettingsRow(
                    title: "Portable preferences",
                    description: "Saves widget layout, menu bar, and notification preferences to JSON. Credentials, server tokens, and local paths are never included.",
                    targetID: "general-portable"
                ) {
                    HStack(spacing: 8) {
                        T3Button(title: "Export…", systemImage: "square.and.arrow.up", kind: .outline, size: .sm) {
                            model.exportPortablePreferences()
                        }
                        .help("Export preferences to JSON")
                        T3Button(title: "Import…", systemImage: "square.and.arrow.down", kind: .outline, size: .sm) {
                            model.importPortablePreferences()
                        }
                        .help("Import preferences from JSON")
                    }
                }
            }

            SettingsSection("Command line") {
                SettingsRow(
                    title: "Install agentpace CLI",
                    description: "Symlinks AgentPace into /opt/homebrew/bin/agentpace (or ~/.local/bin/agentpace) for agentpace --sync-once.",
                    targetID: "general-cli"
                ) {
                    T3Button(title: "Install CLI", kind: .outline, size: .sm) {
                        model.installCLI()
                    }
                }
            }
        }
        .onChange(of: model.generalPrefs) { _, _ in
            model.saveGeneralPrefs()
        }
    }
}

// MARK: - Appearance

struct AppearanceSettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?
    @AppStorage("studioAppearance") private var studioTheme: WidgetAppearanceMode = .system

    private var activePreset: WidgetPreset? {
        let current = model.displaySettings
        return WidgetPreset.allCases.first { current == current.applyingPreset($0.settings) }
    }

    private var iconOnlyHeader: Bool {
        let settings = model.displaySettings
        return settings.showProviderIcons && !settings.showHeaderTitle && !settings.showHeaderSubtitle
    }

    private var quotaOptions: [T3SelectOption<String>] {
        model.activeSnapshot.orderedProviders.map { T3SelectOption(value: $0.id, label: $0.displayTitle) }
    }

    private var accountBinding: Binding<String> {
        let quotas = model.activeSnapshot.orderedProviders
        return Binding(
            get: {
                quotas.contains { $0.id == model.widgetAccountID } ? model.widgetAccountID : (quotas.first?.id ?? "")
            },
            set: { model.widgetAccountID = $0 }
        )
    }

    var body: some View {
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("Color scheme", targetID: "appearance-color-scheme", grouped: false) {
                HStack(spacing: 10) {
                    ForEach(WidgetAppearanceMode.allCases) { mode in
                        SchemeChoiceCard(mode: mode, selected: studioTheme == mode) {
                            studioTheme = mode
                        }
                    }
                }
            }

            SettingsSection("Live preview", targetID: "appearance-preview") {
                VStack(spacing: 0) {
                    WidgetStage(model: model, kind: model.widgetKind, compact: true)
                        .padding(.horizontal, 12)
                        .padding(.top, 12)

                    if model.dataMode != .live {
                        HStack(spacing: 6) {
                            Text("Showing \(model.dataMode.rawValue.lowercased()) demo data.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(SettingsTheme.muted)
                            T3Button(title: "Use live data", kind: .link, size: .xs) {
                                model.dataMode = .live
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }

                    SettingsDivider()
                        .padding(.top, 12)

                    SettingsRow(
                        title: "Layout",
                        description: "Choose the widget layout shown in the live preview.",
                        targetID: "appearance-layout"
                    ) {
                        T3Select(
                            options: ShowcaseWidgetKind.allCases.map {
                                T3SelectOption(value: $0, label: "\($0.title) · \($0.sizeLabel)")
                            },
                            selection: $model.widgetKind,
                            width: 238
                        )
                    }
                    SettingsDivider()
                    SettingsRow(
                        title: "Preview account",
                        description: "Account shown on the widget stage.",
                        targetID: "appearance-account"
                    ) {
                        if quotaOptions.isEmpty {
                            Text("No snapshot yet")
                                .font(.system(size: 11.5))
                                .foregroundStyle(SettingsTheme.muted)
                        } else {
                            T3Select(options: quotaOptions, selection: accountBinding, width: 190)
                        }
                    }
                    SettingsDivider()
                    SettingsRow(
                        title: "Preview appearance",
                        description: "Light, dark, or system appearance for the widget preview.",
                        targetID: "appearance-preview-theme"
                    ) {
                        T3Select(
                            options: WidgetAppearanceMode.allCases.map { T3SelectOption(value: $0, label: $0.rawValue) },
                            selection: $model.appearance,
                            width: 118
                        )
                    }
                    SettingsDivider()
                    SettingsRow(
                        title: "Open Widgets gallery",
                        description: "Inspect every widget size, compare appearances, and export a PNG.",
                        targetID: "appearance-open-widgets"
                    ) {
                        T3Button(title: "Open Widgets", systemImage: "arrow.up.right", kind: .outline, size: .sm) {
                            model.closeSettings()
                            model.selection = .widgets
                        }
                    }
                }
            }

            SettingsSection("Presets", targetID: "appearance-presets", grouped: false) {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(WidgetPreset.allCases) { preset in
                            AppearancePresetCard(preset: preset, selected: activePreset == preset) {
                                applyPreset(preset)
                            }
                        }
                    }
                    Text("Presets reset text and detail options. Provider visibility, accents, clock, and pacing are kept.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsTheme.muted)
                        .padding(.horizontal, 4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SettingsSection("Format") {
                SettingsRow(title: "Palette", targetID: "appearance-palette") {
                    T3Select(
                        options: PaceColorTheme.allCases.map { T3SelectOption(value: $0, label: $0.rawValue) },
                        selection: model.displayBinding(\.colorTheme),
                        width: 152
                    )
                }
                SettingsDivider()
                SettingsRow(title: "Quota", targetID: "appearance-quota") {
                    T3Select(
                        options: [
                            T3SelectOption(value: false, label: "Remaining"),
                            T3SelectOption(value: true, label: "Used"),
                        ],
                        selection: model.displayBinding(\.showUsedPercent),
                        width: 118
                    )
                }
                SettingsDivider()
                SettingsRow(title: "Clock", targetID: "appearance-clock") {
                    T3Select(
                        options: [
                            T3SelectOption(value: false, label: "24-hour"),
                            T3SelectOption(value: true, label: "12-hour"),
                        ],
                        selection: Binding(
                            get: { !model.displaySettings.use24HourClock },
                            set: { model.displayBinding(\.use24HourClock).wrappedValue = !$0 }
                        ),
                        width: 118
                    )
                }
                SettingsDivider()
                SettingsRow(title: "Weekly pacing", targetID: "appearance-pacing") {
                    T3Select(
                        options: PaceScheduleMode.allCases.map {
                            T3SelectOption(value: $0, label: $0 == .calendar7 ? "7 calendar days" : "5 workdays")
                        },
                        selection: model.displayBinding(\.paceSchedule),
                        width: 152
                    )
                }
            }

            SettingsSection("Header & icons") {
                SettingsRow(title: "Header title", targetID: "appearance-header-title") {
                    T3Switch(isOn: model.displayBinding(\.showHeaderTitle))
                }
                SettingsDivider()
                SettingsRow(title: "Header subtitle", targetID: "appearance-header-subtitle") {
                    T3Switch(isOn: model.displayBinding(\.showHeaderSubtitle))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Provider icons",
                    description: "Show the provider mark in widget headers.",
                    targetID: "appearance-provider-icons"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showProviderIcons))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Corner icon cutout",
                    description: iconOnlyHeader
                        ? "Merges both windows into a single notched tile."
                        : "Available with an icon-only header: Provider icons on, title and subtitle off.",
                    targetID: "appearance-icon-cutout",
                    enabled: iconOnlyHeader
                ) {
                    T3Switch(isOn: model.displayBinding(\.useSculptedIconNotch), enabled: iconOnlyHeader)
                }
            }

            SettingsSection("Labels & numbers") {
                SettingsRow(title: "Column headers", targetID: "appearance-column-headers") {
                    T3Switch(isOn: model.displayBinding(\.showColumnHeaders))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Window labels",
                    description: model.displaySettings.showColumnHeaders
                        ? "Label style shown for each quota window."
                        : "Turn on Column headers to choose a label style.",
                    targetID: "appearance-window-labels",
                    enabled: model.displaySettings.showColumnHeaders
                ) {
                    T3Select(
                        options: WindowLabelStyle.allCases.map { T3SelectOption(value: $0, label: $0.displayLabel) },
                        selection: model.displayBinding(\.windowLabelStyle),
                        width: 180,
                        enabled: model.displaySettings.showColumnHeaders
                    )
                }
                SettingsDivider()
                SettingsRow(title: "Window durations", targetID: "appearance-window-durations") {
                    T3Switch(isOn: model.displayBinding(\.showWindowDurations))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Provider names",
                    description: "Used by multi-provider and Lock Screen widgets.",
                    targetID: "appearance-provider-names"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showProviderNames))
                }
                SettingsDivider()
                SettingsRow(title: "Percentage numbers", targetID: "appearance-percentages") {
                    T3Switch(isOn: model.displayBinding(\.showPercentageText))
                }
                SettingsDivider()
                SettingsRow(title: "Reset countdown and clock", targetID: "appearance-reset-time") {
                    T3Switch(isOn: model.displayBinding(\.showResetTime))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Reset format",
                    description: model.displaySettings.showResetTime
                        ? "How reset times appear beside each window."
                        : "Turn on Reset countdown and clock to choose a format.",
                    targetID: "appearance-reset-format",
                    enabled: model.displaySettings.showResetTime
                ) {
                    T3Select(
                        options: ResetTimeStyle.allCases.map { T3SelectOption(value: $0, label: $0.rawValue) },
                        selection: model.displayBinding(\.resetTimeStyle),
                        width: 184,
                        enabled: model.displaySettings.showResetTime
                    )
                }
                SettingsDivider()
                SettingsRow(title: "Pace labels", targetID: "appearance-pace-labels") {
                    T3Switch(isOn: model.displayBinding(\.showPaceLabels))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Forecast text",
                    description: "Shown under the bars in Pace-Tick Bars.",
                    targetID: "appearance-forecast-text"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showForecastText))
                }
            }

            SettingsSection("Bars & markers") {
                SettingsRow(
                    title: "Pace tick",
                    description: "Marks the even-pace target on bars and rings.",
                    targetID: "appearance-pace-tick"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showPaceTick))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Day dividers",
                    description: "Adds day boundaries to weekly bars.",
                    targetID: "appearance-day-dividers"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showWorkdayTicks))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Deficit hatching",
                    description: "Hatches the gap when remaining quota is behind pace.",
                    targetID: "appearance-deficit-hatching"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showDeficitHatch))
                }
                SettingsDivider()
                SettingsRow(
                    title: "Warning markers",
                    description: "Uses warning and critical thresholds from Alerts.",
                    targetID: "appearance-warning-markers"
                ) {
                    T3Switch(isOn: model.displayBinding(\.showWarningMarkers))
                }
            }
        }
    }

    private func applyPreset(_ preset: WidgetPreset) {
        withAnimation(.easeOut(duration: 0.15)) {
            model.displaySettings = model.displaySettings.applyingPreset(preset.settings)
        }
        model.applyDisplaySettings()
    }
}

private struct SchemeChoiceCard: View {
    let mode: WidgetAppearanceMode
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                SchemePreview(mode: mode)
                    .frame(height: 92)
                    .frame(maxWidth: .infinity)
                    .clipped()
                Text(mode.rawValue)
                    .font(.system(size: 12.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(SettingsTheme.foreground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 32)
            }
            .background(SettingsTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? SettingsTheme.primary : (hovering ? SettingsTheme.fieldBorder : SettingsTheme.border),
                        lineWidth: selected ? 1.6 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(mode.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SchemePreview: View {
    let mode: WidgetAppearanceMode

    var body: some View {
        GeometryReader { geo in
            if mode == .system {
                HStack(spacing: 0) {
                    SchemeMiniWindow(light: true)
                        .frame(width: geo.size.width / 2)
                    SchemeMiniWindow(light: false)
                        .frame(width: geo.size.width / 2)
                }
            } else {
                SchemeMiniWindow(light: mode == .light)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SchemeMiniWindow: View {
    let light: Bool

    private var canvas: Color { light ? Color(red: 0.957, green: 0.957, blue: 0.965) : Color(red: 0.035, green: 0.035, blue: 0.043) }
    private var panel: Color { light ? .white : Color(red: 0.094, green: 0.094, blue: 0.106) }
    private var raised: Color { light ? .white : Color(red: 0.145, green: 0.145, blue: 0.165) }
    private var bar: Color { light ? Color(red: 0.86, green: 0.86, blue: 0.88) : Color(red: 0.25, green: 0.25, blue: 0.28) }
    private var barFaint: Color { light ? Color(red: 0.91, green: 0.91, blue: 0.93) : Color(red: 0.19, green: 0.19, blue: 0.22) }
    private var edge: Color { light ? Color.black.opacity(0.08) : Color.white.opacity(0.09) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                canvas

                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(panel)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(edge, lineWidth: 0.75)
                    }
                    .frame(width: w * 0.56, height: h * 0.70)
                    .offset(x: w * 0.08, y: h * 0.17)

                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 1.5).fill(bar).frame(width: w * 0.13, height: 3)
                    RoundedRectangle(cornerRadius: 1.5).fill(barFaint).frame(width: w * 0.31, height: 4)
                    RoundedRectangle(cornerRadius: 1.5).fill(barFaint).frame(width: w * 0.24, height: 4)
                    RoundedRectangle(cornerRadius: 2).fill(SettingsTheme.primary.opacity(0.85)).frame(width: w * 0.37, height: 7)
                        .padding(.top, 3)
                }
                .offset(x: w * 0.13, y: h * 0.28)

                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(raised)
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(edge, lineWidth: 0.75)
                    }
                    .frame(width: w * 0.30, height: h * 0.58)
                    .offset(x: w * 0.63, y: h * 0.12)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(0..<3, id: \.self) { index in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(index == 1 ? SettingsTheme.primary : bar)
                                .frame(width: 4, height: 4)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(barFaint)
                                .frame(width: w * 0.10 - CGFloat(index) * 2, height: 2.5)
                        }
                    }
                }
                .offset(x: w * 0.68, y: h * 0.22)

                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(panel)
                    .overlay {
                        RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(edge, lineWidth: 0.75)
                    }
                    .frame(width: w * 0.37, height: h * 0.15)
                    .offset(x: w * 0.19, y: h * 0.79)

                Circle()
                    .fill(SettingsTheme.primary)
                    .frame(width: 7, height: 7)
                    .offset(x: w * 0.84, y: h * 0.24)
            }
            .clipShape(Rectangle())
        }
    }
}

private struct AppearancePresetCard: View {
    let preset: WidgetPreset
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: preset.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? SettingsTheme.primary : SettingsTheme.muted)
                        .frame(width: 26, height: 26)
                        .background(
                            selected ? SettingsTheme.primarySoft : SettingsTheme.rowHover,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    Text(preset.rawValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(SettingsTheme.foreground)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(SettingsTheme.primary)
                    }
                }
                Text(preset.summary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsTheme.muted)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
            .background(SettingsTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? SettingsTheme.primary : (hovering ? SettingsTheme.fieldBorder : SettingsTheme.border),
                        lineWidth: selected ? 1.5 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(preset.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .settingsHighlight("appearance-preset-\(preset.rawValue)")
    }
}

// MARK: - Menu Bar

struct MenuBarSettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?
    @State private var showPopoverPreview = false
    @State private var draggingAccountID: String?
    @State private var dropTargetAccountID: String?

    private var pinnedBinding: Binding<String> {
        Binding(
            get: { model.menuBarPrefs.selectedAccountID },
            set: { accountID in
                model.menuBarPrefs.selectedAccountID = accountID
                if let account = model.displayAccounts.first(where: { $0.id == accountID }) {
                    model.menuBarPrefs.selectedProvider = account.provider
                }
                model.saveMenuBarPrefs()
            }
        )
    }

    private var pinnedOptions: [T3SelectOption<String>] {
        model.displayAccounts
            .filter { model.displaySettings.isProviderEnabled($0.provider) }
            .map { T3SelectOption(value: $0.id, label: $0.accountDisplayTitle) }
    }

    var body: some View {
        let quota = model.menuBarQuota
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("Preview", targetID: "menu-bar-preview") {
                SettingsCustomRow {
                    HStack(alignment: .top, spacing: 12) {
                        MenuBarPreviewPane(title: "Dark menu bar", dark: true, quota: quota, model: model)
                        MenuBarPreviewPane(title: "Light menu bar", dark: false, quota: quota, model: model)
                    }
                }
                SettingsDivider()
                SettingsRow(
                    title: "Interactive preview",
                    description: "Open the menu bar popover to see how it looks with your current settings.",
                    targetID: "menu-bar-popover-preview"
                ) {
                    T3Button(title: "Open Preview", systemImage: "menubar.rectangle", kind: .outline, size: .sm) {
                        showPopoverPreview.toggle()
                    }
                    .popover(isPresented: $showPopoverPreview, arrowEdge: .bottom) {
                        MenuBarPopoverView(
                            model: model,
                            close: { showPopoverPreview = false },
                            onOpenStudio: {
                                showPopoverPreview = false
                                model.closeSettings()
                            }
                        )
                    }
                }
            }

            SettingsSection("Menu bar item") {
                SettingsRow(
                    title: "Show AgentPace in the menu bar",
                    description: "Display quota status in the macOS menu bar.",
                    targetID: "menu-bar-enabled"
                ) {
                    T3Switch(isOn: $model.menuBarPrefs.enabled)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Menu bar style",
                    description: "Choose how quota windows are arranged in the menu bar.",
                    targetID: "menu-bar-style"
                ) {
                    T3Select(
                        options: MenuBarDisplayStyle.allCases.map { T3SelectOption(value: $0, label: $0.rawValue) },
                        selection: $model.menuBarPrefs.style,
                        width: 230
                    )
                }

                if model.menuBarPrefs.style.usesAppIcon {
                    SettingsDivider()
                    SettingsCustomRow(targetID: "menu-bar-icon") {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Menu bar icon")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(SettingsTheme.foreground)
                                Text("Monochrome icon shown in the menu bar. Clicking it lists every enabled account.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(SettingsTheme.muted)
                                    .lineSpacing(1.5)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: 8) {
                                ForEach(MenuBarIconStyle.allCases) { iconStyle in
                                    SettingsMenuBarIconChoice(
                                        style: iconStyle,
                                        selected: model.menuBarPrefs.appIconStyle == iconStyle
                                    ) {
                                        model.menuBarPrefs.appIconStyle = iconStyle
                                    }
                                }
                            }
                        }
                    }
                } else if model.menuBarPrefs.style.isMultiAccountPace {
                    SettingsDivider()
                    SettingsCustomRow(targetID: "menu-bar-pace-indicator-mode") {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Per-provider indicator")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(SettingsTheme.foreground)
                                Text("Pick how compact or detailed each selected account looks in the menu bar.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(SettingsTheme.muted)
                                    .lineSpacing(1.5)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            HStack(spacing: 8) {
                                ForEach(MenuBarPaceDotMode.allCases) { dotMode in
                                    SettingsPaceDotModeChoice(
                                        mode: dotMode,
                                        selected: model.menuBarPrefs.paceDotMode == dotMode,
                                        model: model
                                    ) {
                                        model.menuBarPrefs.paceDotMode = dotMode
                                    }
                                }
                            }
                        }
                    }
                    SettingsDivider()
                    SettingsCustomRow(targetID: "menu-bar-pace-accounts") {
                        let selectable = model.paceDotSelectableAccounts
                        let defaultIDs = model.defaultPaceDotAccountIDs
                        let activeIDs = model.orderedPaceDotAccountIDs
                        let liveIDs = model.studioSnapshot.orderedProviders.map(\.id)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Displayed accounts")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(SettingsTheme.foreground)
                                    Text("Toggle and reorder the accounts shown left-to-right in your menu bar.")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(SettingsTheme.muted)
                                        .lineSpacing(1.5)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                if !liveIDs.isEmpty && activeIDs != liveIDs {
                                    T3Button(title: "Live only", kind: .link, size: .sm) {
                                        model.menuBarPrefs.paceDotAccountIDs = liveIDs
                                    }
                                }
                                if model.menuBarPrefs.paceDotAccountIDs != nil {
                                    T3Button(title: "Reset", kind: .link, size: .sm) {
                                        model.menuBarPrefs.paceDotAccountIDs = nil
                                    }
                                }
                            }

                            VStack(spacing: 0) {
                                ForEach(Array(selectable.enumerated()), id: \.element.id) { index, account in
                                    let isShown = Binding<Bool>(
                                        get: {
                                            model.menuBarPrefs.isAccountShownInPaceDots(
                                                account.id,
                                                defaultVisibleIDs: defaultIDs
                                            )
                                        },
                                        set: { newValue in
                                            model.menuBarPrefs.setAccountShownInPaceDots(
                                                account.id,
                                                shown: newValue,
                                                defaultVisibleIDs: defaultIDs
                                            )
                                        }
                                    )
                                    let accountQuota = model.studioSnapshot.quota(forAccountID: account.id)
                                    let activePosition = activeIDs.firstIndex(of: account.id)
                                    HStack(spacing: 10) {
                                        Image(systemName: "line.3.horizontal")
                                            .font(.system(size: 9.5, weight: .medium))
                                            .foregroundStyle(SettingsTheme.muted.opacity(activePosition != nil ? 0.65 : 0.25))
                                            .frame(width: 12)
                                            .help("Drag to reorder")
                                            .accessibilityHidden(true)
                                        ProviderIconView(provider: account.provider, size: 15)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(account.accountDisplayTitle)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(SettingsTheme.foreground)
                                                .lineLimit(1)
                                            Text(paceAccountSubtitle(for: accountQuota))
                                                .font(.system(size: 11))
                                                .foregroundStyle(SettingsTheme.muted)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 8)
                                        if let pos = activePosition, activeIDs.count > 1 {
                                            HStack(spacing: 2) {
                                                T3IconButton(systemImage: "chevron.up", label: "Move left in menu bar", size: 22, iconSize: 9.5) {
                                                    model.menuBarPrefs.moveAccountInPaceDots(account.id, offset: -1, defaultVisibleIDs: defaultIDs)
                                                }
                                                .disabled(pos == 0)
                                                T3IconButton(systemImage: "chevron.down", label: "Move right in menu bar", size: 22, iconSize: 9.5) {
                                                    model.menuBarPrefs.moveAccountInPaceDots(account.id, offset: 1, defaultVisibleIDs: defaultIDs)
                                                }
                                                .disabled(pos + 1 >= activeIDs.count)
                                            }
                                        }
                                        T3Switch(isOn: isShown)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .opacity(draggingAccountID == account.id ? 0.45 : 1.0)
                                    .background(
                                        dropTargetAccountID == account.id && draggingAccountID != nil && draggingAccountID != account.id
                                            ? SettingsTheme.primarySoft
                                            : Color.clear
                                    )
                                    .onDrag {
                                        draggingAccountID = account.id
                                        return NSItemProvider(object: account.id as NSString)
                                    }
                                    .onDrop(
                                        of: [.text],
                                        delegate: SettingsAccountDropDelegate(
                                            targetID: account.id,
                                            draggingID: $draggingAccountID,
                                            dropTargetID: $dropTargetAccountID
                                        ) { fromID, toID in
                                            withAnimation(.easeInOut(duration: 0.16)) {
                                                model.reorderPopoverAccount(from: fromID, to: toID)
                                            }
                                        }
                                    )
                                    if index + 1 < selectable.count {
                                        Divider().overlay(SettingsTheme.divider)
                                    }
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(SettingsTheme.field)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(SettingsTheme.border, lineWidth: 1)
                            }

                            HStack(spacing: 12) {
                                paceLegendItem(color: PaceStatus.good.ink, label: "Under pace")
                                paceLegendItem(color: PaceStatus.pace.ink, label: "On pace")
                                paceLegendItem(color: PaceStatus.hot.ink, label: "Over pace")
                                paceLegendItem(color: SettingsTheme.muted.opacity(0.45), label: "Saved / waiting")
                            }
                            .padding(.top, 2)
                        }
                    }
                } else {
                    SettingsDivider()
                    SettingsRow(
                        title: "Pinned account",
                        description: "Account shown in the menu bar.",
                        targetID: "menu-bar-pinned-account"
                    ) {
                        T3Select(options: pinnedOptions, selection: pinnedBinding, width: 206)
                    }
                }

                SettingsDivider()
                SettingsRow(
                    title: "Show pace delta",
                    description: "Display +31% / -24% beside quota percentages.",
                    targetID: "menu-bar-pace-delta"
                ) {
                    T3Switch(isOn: $model.menuBarPrefs.showPaceDelta)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Color pace indicator",
                    description: "Color pace bars and dots green for reserve, blue for on pace, and red for deficit.",
                    targetID: "menu-bar-color-pace"
                ) {
                    T3Switch(isOn: $model.menuBarPrefs.colorPaceIndicator)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Pace sign convention",
                    description: "Choose whether reserve or deficit is shown as positive.",
                    targetID: "menu-bar-pace-sign"
                ) {
                    T3Select(
                        options: [
                            T3SelectOption(value: true, label: "Reserve is +"),
                            T3SelectOption(value: false, label: "Deficit is +"),
                        ],
                        selection: $model.menuBarPrefs.reserveIsPositive,
                        width: 148
                    )
                }
                SettingsDivider()
                SettingsRow(
                    title: "Show pace summary bar",
                    description: "Display the top over-pace count and next reset banner in the popover.",
                    targetID: "menu-bar-pace-summary"
                ) {
                    T3Switch(isOn: $model.menuBarPrefs.showPopoverPaceSummary)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Account subnames",
                    description: "Choose whether to show Primary / work labels or differentiate duplicate accounts with icon badges.",
                    targetID: "menu-bar-account-labels"
                ) {
                    T3Select(
                        options: PopoverAccountSubnameMode.allCases.map {
                            T3SelectOption(value: $0, label: $0.rawValue)
                        },
                        selection: $model.menuBarPrefs.popoverAccountSubnameMode,
                        width: 214
                    )
                }
                SettingsDivider()
                SettingsRow(
                    title: "Refresh when opened",
                    description: "Refresh quotas automatically when opening the menu bar popover.",
                    targetID: "menu-bar-refresh"
                ) {
                    T3Switch(isOn: $model.menuBarPrefs.refreshWhenMenuOpens)
                }
            }
        }
        .onChange(of: model.menuBarPrefs) { _, _ in
            model.saveMenuBarPrefs()
        }
    }

    private func paceAccountSubtitle(for quota: ProviderQuota?) -> String {
        guard let quota else { return "No live reading yet" }
        if StudioAccountQuota(quota, model: model).isStale(at: model.clockNow) {
            return "Saved reading"
        }
        let schedule = model.displaySettings.paceSchedule
        return quota.activeWindows.map { window in
            guard quota.isKnown(window, at: model.clockNow) else { return "\(window.label): —" }
            let pct = window.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent)
            return "\(window.label): \(pct)% · \(window.status(at: model.clockNow, schedule: schedule).label)"
        }.joined(separator: "  ")
    }

    private func paceLegendItem(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(SettingsTheme.muted)
        }
    }
}

private struct SettingsAccountDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    @Binding var dropTargetID: String?
    let onMove: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        dropTargetID = targetID
        guard let sourceID = draggingID, sourceID != targetID else { return }
        onMove(sourceID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetID {
            dropTargetID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        dropTargetID = nil
        return true
    }
}

private struct SettingsPaceDotModeChoice: View {
    let mode: MenuBarPaceDotMode
    let selected: Bool
    @ObservedObject var model: StudioViewModel
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    private var previewImage: NSImage {
        var samplePrefs = model.menuBarPrefs
        samplePrefs.paceDotMode = mode
        let presentation = model.menuBarPaceDotsPresentation(isDark: colorScheme == .dark)
        let sampleEntries = Array(presentation.entries.prefix(2))
        return MenuBarLabelRenderer.renderMultiAccountPaceDots(
            entries: sampleEntries,
            prefs: samplePrefs,
            displaySettings: model.displaySettings,
            now: model.clockNow,
            forDarkBackground: colorScheme == .dark
        )
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(nsImage: previewImage)
                        .interpolation(.high)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(colorScheme == .dark ? Color(red: 0.09, green: 0.14, blue: 0.15) : Color(white: 0.93))
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(mode.rawValue)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(SettingsTheme.foreground)
                        .lineLimit(1)
                    Text(mode.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(SettingsTheme.muted)
                        .lineLimit(1)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? SettingsTheme.primarySoft : (hovering ? SettingsTheme.fieldHover : SettingsTheme.field))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        selected ? SettingsTheme.primary : (hovering ? SettingsTheme.fieldBorder : SettingsTheme.border),
                        lineWidth: selected ? 1.5 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(mode.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MenuBarPreviewPane: View {
    let title: String
    let dark: Bool
    let quota: ProviderQuota?
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(SettingsTheme.muted)
            HStack(spacing: 12) {
                preview
                Spacer(minLength: 0)
                Text("11:42")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(dark ? Color.white.opacity(0.9) : Color.black.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(dark ? Color(red: 0.09, green: 0.14, blue: 0.15) : Color(white: 0.94))
            )
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var preview: some View {
        if model.menuBarPrefs.style.usesAppIcon {
            Image(nsImage: MenuBarLabelRenderer.renderAppIcon(
                style: model.menuBarPrefs.appIconStyle,
                tint: dark ? .white : NSColor(white: 0.1, alpha: 1)
            ))
            .interpolation(.high)
        } else if model.menuBarPrefs.style.isMultiAccountPace {
            let presentation = model.menuBarPaceDotsPresentation(isDark: dark)
            Image(nsImage: MenuBarLabelRenderer.renderMultiAccountPaceDots(
                entries: presentation.entries,
                prefs: model.menuBarPrefs,
                displaySettings: model.displaySettings,
                now: model.clockNow,
                forDarkBackground: dark
            ))
            .interpolation(.high)
        } else if let quota {
            let label = model.menuBarLabelPresentation(for: quota, isDark: dark)
            Image(nsImage: MenuBarLabelRenderer.render(
                quota: quota,
                prefs: label.preferences,
                displaySettings: model.displaySettings,
                now: model.clockNow,
                forDarkBackground: dark
            ))
            .interpolation(.high)
        } else {
            Text("--")
                .foregroundStyle(dark ? Color.white : Color.black)
        }
    }
}

private struct SettingsMenuBarIconChoice: View {
    let style: MenuBarIconStyle
    let selected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(nsImage: MenuBarLabelRenderer.renderAppIcon(
                    style: style,
                    tint: colorScheme == .dark ? .white : NSColor(white: 0.1, alpha: 1)
                ))
                .interpolation(.high)
                .frame(height: 20)
                Text(style.rawValue)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? SettingsTheme.primary : SettingsTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                selected ? SettingsTheme.primarySoft : (hovering ? SettingsTheme.rowHover : Color.clear),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        selected ? SettingsTheme.primary.opacity(0.6) : SettingsTheme.border,
                        lineWidth: selected ? 1.4 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(style.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Alerts

struct AlertsSettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?
    @State private var previous: NotificationPreferences?

    private var enabled: Bool {
        let prefs = model.notificationPrefs
        return prefs.thresholdWarnings || prefs.paceWarnings || prefs.resetNotifications || prefs.quotaDepletedAndRestored
    }

    private var master: Binding<Bool> {
        Binding(
            get: { enabled },
            set: { on in
                var prefs = model.notificationPrefs
                if on {
                    let restore = previous ?? NotificationPreferences()
                    prefs.thresholdWarnings = restore.thresholdWarnings
                    prefs.paceWarnings = restore.paceWarnings
                    prefs.resetNotifications = restore.resetNotifications
                    prefs.quotaDepletedAndRestored = restore.quotaDepletedAndRestored
                } else {
                    previous = prefs
                    prefs.thresholdWarnings = false
                    prefs.paceWarnings = false
                    prefs.resetNotifications = false
                    prefs.quotaDepletedAndRestored = false
                }
                model.notificationPrefs = prefs
            }
        )
    }

    var body: some View {
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("Notifications") {
                SettingsRow(
                    title: "Enable alerts",
                    description: "Threshold, pace, reset, and depletion alerts in Notification Center.",
                    targetID: "alerts-enabled"
                ) {
                    T3Switch(isOn: master)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Over pace",
                    description: "Notify when remaining quota is burning faster than the pace schedule.",
                    targetID: "alerts-pace"
                ) {
                    T3Switch(isOn: $model.notificationPrefs.paceWarnings)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Quota resets",
                    description: "Notify when a session or weekly window resets.",
                    targetID: "alerts-reset"
                ) {
                    T3Switch(isOn: $model.notificationPrefs.resetNotifications)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Quota depleted and restored",
                    description: "Notify when quota runs out or becomes available again.",
                    targetID: "alerts-depleted"
                ) {
                    T3Switch(isOn: $model.notificationPrefs.quotaDepletedAndRestored)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Warning and critical thresholds",
                    description: "Notify when remaining quota falls below the warning and critical levels.",
                    targetID: "alerts-thresholds-enabled"
                ) {
                    T3Switch(isOn: $model.notificationPrefs.thresholdWarnings)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Play sound",
                    description: "Play the default notification sound with alerts.",
                    targetID: "alerts-sound"
                ) {
                    T3Switch(isOn: $model.notificationPrefs.playSound)
                }
            }

            SettingsSection("Default thresholds") {
                thresholdRow(
                    title: "Session warning",
                    description: "Remaining 5-hour quota that triggers a warning.",
                    key: \.sessionWarning,
                    targetID: "alerts-session-warning",
                    range: Double(min(98, max(2, model.displaySettings.warningThresholds.sessionCritical + 1)))...99
                )
                SettingsDivider()
                thresholdRow(
                    title: "Session critical",
                    description: "Remaining 5-hour quota that triggers a critical alert.",
                    key: \.sessionCritical,
                    targetID: "alerts-session-critical",
                    range: 1...Double(max(2, min(98, model.displaySettings.warningThresholds.sessionWarning - 1)))
                )
                SettingsDivider()
                thresholdRow(
                    title: "Weekly warning",
                    description: "Remaining 7-day quota that triggers a warning.",
                    key: \.weeklyWarning,
                    targetID: "alerts-weekly-warning",
                    range: Double(min(98, max(2, model.displaySettings.warningThresholds.weeklyCritical + 1)))...99
                )
                SettingsDivider()
                thresholdRow(
                    title: "Weekly critical",
                    description: "Remaining 7-day quota that triggers a critical alert.",
                    key: \.weeklyCritical,
                    targetID: "alerts-weekly-critical",
                    range: 1...Double(max(2, min(98, model.displaySettings.warningThresholds.weeklyWarning - 1)))
                )
                SettingsDivider()
                SettingsRow(
                    title: "Preview notification",
                    description: "Send a test notification to check permissions and sound.",
                    targetID: "alerts-preview"
                ) {
                    T3Button(title: "Send Test", systemImage: "bell.badge", kind: .outline, size: .sm) {
                        QuotaNotificationManager.shared.sendTestNotification(playSound: model.notificationPrefs.playSound)
                        model.showToast("Sent test notification")
                    }
                }
            }

            SettingsSection("Provider overrides", targetID: "alerts-provider-overrides") {
                SettingsCustomRow(verticalPadding: 10) {
                    Text("Overrides apply to threshold alerts for every account with that provider.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(SettingsTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(model.allProviders.enumerated()), id: \.element.id) { index, provider in
                    SettingsDivider()
                    providerOverrideRow(provider, index: index)
                }
            }
        }
        .onChange(of: model.notificationPrefs) { _, _ in
            model.saveNotificationPrefs()
        }
    }

    private func thresholdRow(
        title: String,
        description: String,
        key: WritableKeyPath<QuotaWarningThresholds, Int>,
        targetID: String,
        range: ClosedRange<Double>
    ) -> some View {
        SettingsRow(title: title, description: description, targetID: targetID) {
            T3Slider(
                value: Binding(
                    get: {
                        min(range.upperBound, max(range.lowerBound, Double(model.displaySettings.warningThresholds[keyPath: key])))
                    },
                    set: {
                        model.displaySettings.warningThresholds[keyPath: key] = Int($0)
                        model.applyDisplaySettings()
                    }
                ),
                range: range,
                width: 150
            )
        }
    }

    private func overrideBinding(for provider: TrackedProvider) -> Binding<ProviderWarningOverride> {
        Binding(
            get: {
                model.displaySettings.providerWarningOverrides[provider.rawValue]
                    ?? ProviderWarningOverride(thresholds: model.displaySettings.warningThresholds)
            },
            set: {
                model.displaySettings.providerWarningOverrides[provider.rawValue] = $0
                model.applyDisplaySettings()
            }
        )
    }

    @ViewBuilder
    private func providerOverrideRow(_ provider: TrackedProvider, index: Int) -> some View {
        let binding = overrideBinding(for: provider)
        let override = binding.wrappedValue
        SettingsRow(
            title: provider.displayName,
            description: providerOverrideSummary(override.mode)
        ) {
            T3Select(
                options: [
                    T3SelectOption(value: ProviderWarningOverrideMode.global, label: "Use defaults"),
                    T3SelectOption(value: ProviderWarningOverrideMode.custom, label: "Custom"),
                    T3SelectOption(value: ProviderWarningOverrideMode.off, label: "Off"),
                ],
                selection: binding.mode,
                width: 132
            )
        } detail: {
            if override.mode == .custom {
                customThresholdEditor(binding)
            }
        }
    }

    private func providerOverrideSummary(_ mode: ProviderWarningOverrideMode) -> String {
        switch mode {
        case .global: return "Using the default thresholds above."
        case .custom: return "Custom thresholds for this provider."
        case .off: return "Threshold alerts are off for this provider."
        }
    }

    private func customThresholdEditor(_ override: Binding<ProviderWarningOverride>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Session · 5h")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SettingsTheme.muted)
            customThresholdSlider("Warning", key: \.sessionWarning, override: override)
            customThresholdSlider("Critical", key: \.sessionCritical, override: override)
            SettingsDivider()
            Text("Weekly · 7d")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(SettingsTheme.muted)
            customThresholdSlider("Warning", key: \.weeklyWarning, override: override)
            customThresholdSlider("Critical", key: \.weeklyCritical, override: override)
        }
        .padding(12)
        .background(SettingsTheme.background.opacity(0.65), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(SettingsTheme.border.opacity(0.75), lineWidth: 1)
        }
    }

    private func customThresholdSlider(
        _ label: String,
        key: WritableKeyPath<QuotaWarningThresholds, Int>,
        override: Binding<ProviderWarningOverride>
    ) -> some View {
        let thresholds = override.wrappedValue.thresholds
        let range: ClosedRange<Double>
        switch key {
        case \.sessionWarning:
            range = Double(min(98, max(2, thresholds.sessionCritical + 1)))...99
        case \.sessionCritical:
            range = 1...Double(max(2, min(98, thresholds.sessionWarning - 1)))
        case \.weeklyWarning:
            range = Double(min(98, max(2, thresholds.weeklyCritical + 1)))...99
        default:
            range = 1...Double(max(2, min(98, thresholds.weeklyWarning - 1)))
        }
        return HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(SettingsTheme.muted)
                .frame(width: 50, alignment: .leading)
            T3Slider(
                value: Binding(
                    get: {
                        min(range.upperBound, max(range.lowerBound, Double(thresholds[keyPath: key])))
                    },
                    set: { newValue in
                        var updated = override.wrappedValue
                        updated.thresholds[keyPath: key] = Int(newValue)
                        override.wrappedValue = updated
                    }
                ),
                range: range,
                width: 160
            )
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Sync

struct SyncSettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?

    var body: some View {
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("Automatic sync") {
                SettingsRow(
                    title: "Refresh interval",
                    description: "Applies to both in-app polling and the background LaunchAgent.",
                    targetID: "sync-refresh"
                ) {
                    T3Select(
                        options: RefreshIntervalOption.allCases.map { T3SelectOption(value: $0, label: $0.label) },
                        selection: $model.generalPrefs.refreshInterval,
                        width: 96
                    )
                }
                SettingsDivider()
                SettingsRow(
                    title: "Low Power Mode throttle",
                    description: "Limits automatic background syncs to every 30 minutes in Low Power Mode. Manual refresh still runs immediately.",
                    targetID: "sync-low-power"
                ) {
                    T3Switch(isOn: $model.generalPrefs.lowPowerModeThrottle)
                }
                SettingsDivider()
                SettingsRow(
                    title: "Background Auto-Sync LaunchAgent",
                    description: "Updates Notification Center widgets even when AgentPace is closed.",
                    targetID: "sync-launchagent"
                ) {
                    T3Button(title: model.launchAgentInstalled ? "Disable" : "Install", kind: .outline, size: .sm) {
                        model.toggleLaunchAgent()
                    }
                }
            }

            SettingsSection("Snapshot") {
                SettingsRow(
                    title: "Copy Snapshot JSON for iPhone",
                    description: "Quota numbers and any account names you typed. Credentials and account identifiers are never included.",
                    targetID: "sync-copy-snapshot"
                ) {
                    T3Button(title: "Copy JSON", systemImage: "doc.on.doc", kind: .outline, size: .sm) {
                        model.copySnapshotJSONToClipboard()
                    }
                }
            }
        }
    }
}

// MARK: - Security

struct SecuritySettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?

    private let protections = [
        "Never reads browser cookies from Chrome, Safari, Arc, or Firefox.",
        "Widget extensions run in the App Sandbox with no network access.",
        "Built with Hardened Runtime and no third-party Swift packages.",
        "Runs CLI binaries directly without a shell and checks file ownership and permissions.",
        "Saved snapshot files use 0600 permissions, reject symlinks, and omit emails, account IDs, and tokens.",
    ]

    var body: some View {
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("Privacy & data sources") {
                SettingsRow(
                    title: "Credential-free mode",
                    description: "Uses local quota logs, caches, and in-app usage entries. Disables authenticated CLIs, credential file reads, and Keychain access.",
                    targetID: "security-credential-free"
                ) {
                    T3Switch(isOn: $model.disableKeychainAccess)
                }
                .onChange(of: model.disableKeychainAccess) { _, _ in
                    model.updateFetchPreferences()
                }
                SettingsDivider()
                SettingsRow(
                    title: "Direct Claude OAuth",
                    description: "Allow direct Claude OAuth using Claude Code’s credential file or Keychain.",
                    targetID: "security-claude-oauth",
                    enabled: model.fetchPreferences.credentialUseAllowed
                ) {
                    T3Switch(
                        isOn: $model.allowClaudeKeychainOAuth,
                        enabled: model.fetchPreferences.credentialUseAllowed
                    )
                }
                .onChange(of: model.allowClaudeKeychainOAuth) { _, _ in
                    model.updateFetchPreferences()
                }

                if model.fetchPreferences.effectiveClaudeOAuth {
                    SettingsDivider()
                    SettingsRow(
                        title: "Authorize Claude Keychain Access",
                        description: "Grant AgentPace access to the Claude Code credential item.",
                        targetID: "security-authorize-claude"
                    ) {
                        T3Button(title: "Authorize…", kind: .outline, size: .sm) {
                            StandaloneQuotaFetcher.authorizeClaudeKeychain(preferences: model.fetchPreferences)
                            Task { await model.refreshNow(forceReload: true) }
                        }
                    }
                }
            }

            SettingsSection("Security", targetID: "security-details") {
                ForEach(Array(protections.enumerated()), id: \.offset) { index, text in
                    if index > 0 { SettingsDivider() }
                    SettingsCustomRow {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(SettingsTheme.success)
                                .padding(.top, 1)
                            Text(text)
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsTheme.foreground.opacity(0.82))
                                .lineSpacing(1.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - About

struct AboutSettingsPage: View {
    @ObservedObject var model: StudioViewModel
    let focusTarget: SettingsFocusTarget?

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
            return ""
        case .checking:
            return "Checking GitHub…"
        case .upToDate(let latestVersion):
            if latestVersion != nil {
                return "Up to date."
            }
            return "No releases published on this channel yet."
        case .available:
            return "Update available."
        case .failed(let message):
            return message
        }
    }

    private var buildKindColor: Color {
        let version = AppUpdateChecker.currentVersion
        if version.isDeveloperBuild { return SettingsTheme.primary }
        if version.isBetaBuild { return SettingsTheme.warning }
        return SettingsTheme.success
    }

    private var channelBinding: Binding<UpdateChannel> {
        Binding(
            get: { model.updateChannel },
            set: { model.setUpdateChannel($0) }
        )
    }

    var body: some View {
        SettingsPageScroll(focusTarget: focusTarget) {
            SettingsSection("") {
                SettingsCustomRow {
                    HStack(alignment: .center, spacing: 14) {
                        if let icon = studioAppIcon() {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 0) {
                                Text("Agent").foregroundStyle(SettingsTheme.foreground)
                                Text("Pace").foregroundStyle(SettingsTheme.success)
                            }
                            .font(.system(size: 21, weight: .bold))
                            .tracking(-0.3)

                            Text("Quota widgets and menu bar tracking for AI coding tools.")
                                .font(.system(size: 12))
                                .foregroundStyle(SettingsTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)

                            FlowLayout(spacing: 6) {
                                AboutPill(text: AppUpdateChecker.buildKindLabel, color: buildKindColor)
                                if AppVariant.isProfileBuild && !AppVariant.profile.isEmpty {
                                    AboutPill(text: "Profile: \(AppVariant.profile)", color: DevBuild.color)
                                }
                                AboutPill(text: "macOS 14+", color: SettingsTheme.success)
                                AboutPill(text: "iOS 17+", color: SettingsTheme.primary)
                                AboutPill(text: "No dependencies", color: SettingsTheme.muted)
                                AboutPill(text: "MIT", color: SettingsTheme.muted)
                            }
                            .padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }
                }
                SettingsDivider()
                SettingsCustomRow(targetID: "about-version") {
                    HStack(alignment: .center, spacing: 24) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Version")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(SettingsTheme.foreground)
                                Text(AppUpdateChecker.currentVersionDisplay)
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(SettingsTheme.muted)
                                    .padding(.horizontal, 6)
                                    .frame(height: 18)
                                    .background(SettingsTheme.rowHover, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }
                            if !updateStatusText.isEmpty {
                                Text(updateStatusText)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(SettingsTheme.muted)
                                    .lineSpacing(1.5)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        T3Button(title: updateButtonTitle, kind: .outline, size: .sm) {
                            Task { await model.checkForUpdates() }
                        }
                        .disabled(model.updateState.isChecking)
                    }
                }
                SettingsDivider()
                SettingsRow(
                    title: "Update channel",
                    description: model.updateChannel.blurb,
                    targetID: "about-update-channel"
                ) {
                    T3Select(
                        options: UpdateChannel.allCases.map { T3SelectOption(value: $0, label: $0.label) },
                        selection: channelBinding,
                        width: 128
                    )
                }

                if case .available(let update) = model.updateState {
                    SettingsDivider()
                    SettingsCustomRow(targetID: "about-update-available") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .center, spacing: 16) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Update ready to download")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(SettingsTheme.foreground)
                                    Text(update.latest.versionLine(at: model.clockNow))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(SettingsTheme.muted)
                                }
                                Spacer(minLength: 0)
                                T3Button(
                                    title: update.latest.preferredAsset != nil ? "Download Update" : "Open Release",
                                    systemImage: "arrow.down",
                                    kind: .primary,
                                    size: .sm
                                ) {
                                    model.openUpdateDownload(update.latest)
                                }
                            }
                            ReleaseNotesContent(
                                update: update,
                                now: model.clockNow,
                                onOpenRelease: { model.openReleaseNotes(for: update) }
                            )
                        }
                    }
                }
            }

            SettingsSection("Links") {
                SettingsLinkRow(
                    title: "GitHub Repository",
                    targetID: "about-github",
                    url: "https://github.com/ChristianEllehammer/agent-pace"
                )
                SettingsDivider()
                SettingsLinkRow(
                    title: "Website & Documentation",
                    targetID: "about-website",
                    url: "https://christianellehammer.github.io/agent-pace/"
                )
                SettingsDivider()
                SettingsLinkRow(
                    title: "Security Architecture (SECURITY.md)",
                    targetID: "about-security",
                    url: "https://github.com/ChristianEllehammer/agent-pace/blob/main/SECURITY.md"
                )
                SettingsDivider()
                SettingsLinkRow(
                    title: "Sponsor on GitHub",
                    subtitle: "No ads, accounts, or telemetry.",
                    targetID: "about-sponsor",
                    url: "https://github.com/sponsors/ChristianEllehammer"
                )
            }

            SettingsSection("Acknowledgements") {
                SettingsCustomRow(targetID: "about-acknowledgements") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Inspired by CodexBar by Peter Steinberger (@steipete).")
                            .font(.system(size: 12))
                            .foregroundStyle(SettingsTheme.foreground.opacity(0.82))
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 14) {
                            T3Button(title: "CodexBar ↗", kind: .link, size: .xs) {
                                openExternal("https://github.com/steipete/CodexBar")
                            }
                            T3Button(title: "@steipete ↗", kind: .link, size: .xs) {
                                openExternal("https://github.com/steipete")
                            }
                        }
                    }
                }
            }
        }
    }

    private func openExternal(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}

private struct AboutPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(color.opacity(0.10), in: Capsule())
    }
}

private struct SettingsLinkRow: View {
    let title: String
    var subtitle: String? = nil
    let targetID: String?
    let url: String
    @State private var hovering = false

    var body: some View {
        Button {
            if let url = URL(string: url) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SettingsTheme.foreground)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsTheme.muted)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(SettingsTheme.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(hovering ? SettingsTheme.rowHover : Color.clear)
            .contentShape(Rectangle())
            .settingsHighlight(targetID, rounded: false)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
