import AppKit
import Foundation
import SwiftUI

// MARK: - Onboarding State

enum OnboardingStatus: String, Codable, Sendable, Equatable {
    case notStarted
    case inProgress
    case skipped
    case completed
}

enum OnboardingStep: String, CaseIterable, Codable, Sendable, Identifiable {
    case welcome
    case providers
    case menuBar
    case background
    case finish

    var id: String { rawValue }

    var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .providers: return "Connect providers"
        case .menuBar: return "Menu bar"
        case .background: return "Keep quotas fresh"
        case .finish: return "All set"
        }
    }
}

struct OnboardingProgress: Codable, Sendable, Equatable {
    var status: OnboardingStatus
    var step: OnboardingStep

    init(status: OnboardingStatus = .notStarted, step: OnboardingStep = .welcome) {
        self.status = status
        self.step = step
    }

    static let defaultsKey = "agentpace.onboarding.v1"

    static func loadFromDefaults() -> OnboardingProgress {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(OnboardingProgress.self, from: data) else {
            return OnboardingProgress()
        }
        return decoded
    }

    func saveToDefaults() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - Studio ViewModel Integration

@MainActor
extension StudioViewModel {
    var onboardingStepIndex: Int {
        OnboardingStep.allCases.firstIndex(of: onboarding.step) ?? 0
    }

    var onboardingStepNumber: Int {
        onboardingStepIndex + 1
    }

    var onboardingTotalSteps: Int {
        OnboardingStep.allCases.count
    }

    var onboardingProgressFraction: Double {
        Double(onboardingStepNumber) / Double(max(1, onboardingTotalSteps))
    }

    var showsOnboardingResume: Bool {
        guard !isOnboardingPresented else { return false }
        return onboarding.status == .skipped || onboarding.status == .inProgress
    }

    var onboardingStatusSummary: String {
        let location = "Step \(onboardingStepNumber) of \(onboardingTotalSteps): \(onboarding.step.title)"
        switch onboarding.status {
        case .notStarted:
            return "Walk through providers, the menu bar, background sync, and widgets."
        case .inProgress:
            return "Paused at \(location). Resume whenever you want."
        case .skipped:
            return "Skipped at \(location). Resume whenever you want."
        case .completed:
            return "You can open the setup guide again anytime."
        }
    }

    /// Shows the guide automatically on first launch and resumes an unfinished guide.
    func prepareOnboardingIfNeeded() {
        switch onboarding.status {
        case .notStarted:
            onboarding.status = .inProgress
            onboarding.step = .welcome
            saveOnboardingState()
            isOnboardingPresented = true
        case .inProgress:
            isOnboardingPresented = true
        case .skipped, .completed:
            break
        }
    }

    /// Resumes the saved step, starts a fresh guide, or replays a completed one from step one.
    func presentOnboarding() {
        if onboarding.status == .notStarted || onboarding.status == .completed {
            onboarding.step = .welcome
        }
        onboarding.status = .inProgress
        saveOnboardingState()
        isOnboardingPresented = true
    }

    func replayOnboarding() {
        onboarding = OnboardingProgress(status: .inProgress, step: .welcome)
        saveOnboardingState()
        isOnboardingPresented = true
    }

    func skipOnboarding() {
        guard onboarding.status != .completed else {
            isOnboardingPresented = false
            return
        }
        onboarding.status = .skipped
        saveOnboardingState()
        isOnboardingPresented = false
    }

    func completeOnboarding(destination: SidebarDestination? = nil) {
        onboarding.status = .completed
        onboarding.step = .finish
        saveOnboardingState()
        isOnboardingPresented = false
        if let destination {
            selection = destination
        }
        showToast("Setup guide complete")
    }

    func goToOnboardingStep(_ step: OnboardingStep) {
        onboarding.step = step
        if onboarding.status == .notStarted || onboarding.status == .completed {
            onboarding.status = .inProgress
        }
        saveOnboardingState()
    }

    func advanceOnboarding() {
        let steps = OnboardingStep.allCases
        guard let index = steps.firstIndex(of: onboarding.step) else {
            goToOnboardingStep(.welcome)
            return
        }
        if index + 1 < steps.count {
            goToOnboardingStep(steps[index + 1])
        } else {
            completeOnboarding()
        }
    }

    func goBackOnboarding() {
        let steps = OnboardingStep.allCases
        guard let index = steps.firstIndex(of: onboarding.step), index > 0 else { return }
        goToOnboardingStep(steps[index - 1])
    }

    /// Leaves the guide open in progress at `step`, then navigates to `destination`.
    func leaveOnboarding(for destination: SidebarDestination, step: OnboardingStep) {
        onboarding.step = step
        onboarding.status = .inProgress
        saveOnboardingState()
        isOnboardingPresented = false
        selection = destination
    }

    private func saveOnboardingState() {
        onboarding.saveToDefaults()
    }
}

// MARK: - Onboarding Overlay

struct OnboardingOverlay: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.black
                .opacity(colorScheme == .dark ? 0.58 : 0.34)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { }

            panel
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AgentPace setup guide")
    }

    private var panel: some View {
        HStack(spacing: 0) {
            OnboardingStepRail(model: model)

            Rectangle()
                .fill(StudioTheme.hairline)
                .frame(width: 1)

            OnboardingStepContent(model: model)
        }
        .frame(width: 860, height: 590)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(StudioTheme.cardFill)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.52 : 0.24), radius: 36, y: 16)
    }
}

private struct OnboardingStepRail: View {
    @ObservedObject var model: StudioViewModel
    @State private var hoveredStep: OnboardingStep?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader
                .padding(.bottom, 24)

            HStack(spacing: 6) {
                Text("YOUR PROGRESS")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(StudioTheme.muted)
                Spacer(minLength: 4)
                Text("\(model.onboardingStepNumber) of \(model.onboardingTotalSteps)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(StudioTheme.muted)
            }
            .padding(.bottom, 7)

            progressBar
                .padding(.bottom, 18)

            VStack(spacing: 4) {
                ForEach(OnboardingStep.allCases) { step in
                    railStep(step)
                }
            }

            Spacer(minLength: 12)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StudioTheme.accentGreen)
                    Text("Saved automatically")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.muted)
                }
                Text("Skip anytime. Resume from the sidebar or General settings.")
                    .font(.system(size: 10))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(1.5)
            }
        }
        .padding(22)
        .frame(width: 242, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(StudioTheme.sidebarFill)
    }

    private var brandHeader: some View {
        HStack(spacing: 10) {
            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text("Agent")
                        .foregroundStyle(StudioTheme.ink)
                    Text("Pace")
                        .foregroundStyle(StudioTheme.accentGreen)
                }
                .font(.system(size: 14.5, weight: .bold))
                .tracking(-0.2)
                Text("Setup guide")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(StudioTheme.muted)
            }
            Spacer(minLength: 0)
        }
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(StudioTheme.softFill)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [StudioTheme.accentGreen, StudioTheme.accentBlue],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(5, proxy.size.width * CGFloat(model.onboardingProgressFraction)))
            }
        }
        .frame(height: 5)
    }

    private func railStep(_ step: OnboardingStep) -> some View {
        let index = OnboardingStep.allCases.firstIndex(of: step) ?? 0
        let isCurrent = model.onboarding.step == step
        let isDone = index < model.onboardingStepIndex
        let isHovered = hoveredStep == step

        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                model.goToOnboardingStep(step)
            }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(circleFill(isCurrent: isCurrent, isDone: isDone))
                        .frame(width: 22, height: 22)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Text("\(index + 1)")
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(isCurrent ? Color.white : StudioTheme.muted)
                    }
                }
                Text(step.title)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(textColor(isCurrent: isCurrent, isDone: isDone))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if isCurrent {
                    Circle()
                        .fill(StudioTheme.accentBlue)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isCurrent ? StudioTheme.selectionFill : (isHovered ? StudioTheme.softFill : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isCurrent ? StudioTheme.selectionBorder : Color.clear, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredStep = hovering ? step : (hoveredStep == step ? nil : hoveredStep)
        }
        .help("Step \(index + 1): \(step.title)")
        .accessibilityIdentifier("onboarding-step-\(step.rawValue)")
    }

    private func circleFill(isCurrent: Bool, isDone: Bool) -> Color {
        if isCurrent { return StudioTheme.accentBlue }
        if isDone { return StudioTheme.accentGreen }
        return StudioTheme.softFill
    }

    private func textColor(isCurrent: Bool, isDone: Bool) -> Color {
        if isCurrent { return StudioTheme.ink }
        if isDone { return StudioTheme.ink.opacity(0.84) }
        return StudioTheme.muted
    }
}

private struct OnboardingStepContent: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
                .padding(.bottom, 18)

            stepBody
                .id(model.onboarding.step)
                .transition(.opacity)

            Spacer(minLength: 14)

            footer
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.18), value: model.onboarding.step)
    }

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("STEP \(model.onboardingStepNumber) OF \(model.onboardingTotalSteps)")
                .font(.system(size: 10, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(StudioTheme.accentGreen)

            Spacer(minLength: 8)

            Button("Skip for now") {
                model.skipOnboarding()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(StudioTheme.muted)
            .keyboardShortcut(.cancelAction)
            .help("Skip for now. Your place is saved so you can resume later.")
            .accessibilityIdentifier("onboarding-skip")
        }
    }

    @ViewBuilder
    private var stepBody: some View {
        switch model.onboarding.step {
        case .welcome:
            OnboardingWelcomeStep()
        case .providers:
            OnboardingProvidersStep(model: model)
        case .menuBar:
            OnboardingMenuBarStep(model: model)
        case .background:
            OnboardingBackgroundStep(model: model)
        case .finish:
            OnboardingFinishStep(model: model)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if model.onboarding.step != .welcome {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.goBackOnboarding()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                        Text("Back")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("onboarding-back")
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if model.onboarding.step == .finish {
                        model.completeOnboarding()
                    } else {
                        model.advanceOnboarding()
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Text(primaryButtonTitle)
                    Image(systemName: model.onboarding.step == .finish ? "checkmark" : "arrow.right")
                }
                .font(.system(size: 12.5, weight: .semibold))
                .frame(minWidth: 96)
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioTheme.accentBlue)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding-primary")
        }
    }

    private var primaryButtonTitle: String {
        switch model.onboarding.step {
        case .welcome: return "Get started"
        case .finish: return "Finish setup"
        default: return "Continue"
        }
    }
}

// MARK: - Onboarding Steps

private struct OnboardingStepHeading: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 25, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(StudioTheme.ink)
            Text(detail)
                .font(.system(size: 12.5))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        }
    }
}

private struct OnboardingWelcomeStep: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                welcomeIcon
                VStack(alignment: .leading, spacing: 5) {
                    Text("Welcome to AgentPace")
                        .font(.system(size: 25, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(StudioTheme.ink)
                    Text("Check how much AI quota you have left and whether it will last until reset.")
                        .font(.system(size: 13))
                        .foregroundStyle(StudioTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("Set up your providers, menu bar item, and background sync in a few steps. You can skip now and resume later.")
                .font(.system(size: 12))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)

            VStack(spacing: 9) {
                featureRow(
                    icon: "lock.shield.fill",
                    tint: StudioTheme.accentGreen,
                    title: "Local and private",
                    detail: "Reads your existing CLI logins and local hooks. No browser cookies, telemetry, or account required."
                )
                featureRow(
                    icon: "menubar.rectangle",
                    tint: StudioTheme.accentBlue,
                    title: "Menu bar and widgets",
                    detail: "Show session and weekly quotas in the menu bar and Notification Center widgets."
                )
                featureRow(
                    icon: "speedometer",
                    tint: StudioTheme.accentIndigo,
                    title: "Track your pace",
                    detail: "See if you are ahead of or behind an even burn toward reset."
                )
            }
        }
    }

    private var welcomeIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(StudioTheme.brandGradient)
                .frame(width: 74, height: 74)
                .blur(radius: 16)
                .opacity(0.35)

            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 66, height: 66)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(StudioTheme.accentGreen)
                    .frame(width: 66, height: 66)
            }
        }
    }

    private func featureRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(StudioTheme.softFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder.opacity(0.75), lineWidth: 0.7)
        )
    }
}

private struct OnboardingProvidersStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OnboardingStepHeading(
                title: "Connect your providers",
                detail: "AgentPace reads quotas from tools you already use. Start with Codex, Claude, or Antigravity."
            )

            HStack(alignment: .center, spacing: 10) {
                Text("PRIMARY PROVIDERS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(StudioTheme.muted)

                Spacer(minLength: 8)

                Button {
                    Task { await model.refreshNow(forceReload: true) }
                } label: {
                    HStack(spacing: 5) {
                        if model.isSyncing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        Text(model.isSyncing ? "Checking…" : "Check again")
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(StudioTheme.accentBlue)
                .disabled(model.isSyncing)
            }

            VStack(spacing: 8) {
                ForEach(TrackedProvider.primaryThree) { provider in
                    providerRow(provider)
                }
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .padding(.top, 1)
                Text("Opening provider setup pauses the guide. Resume it from the sidebar. Gemini, Copilot, Cursor, Windsurf, and OpenRouter are also under Providers.")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func providerRow(_ provider: TrackedProvider) -> some View {
        let live = model.isProviderLive(provider)
        let enabled = model.displaySettings.isProviderEnabled(provider)
        let pillText = live ? "Live" : (enabled ? "Needs setup" : "Off")
        let pillColor = live ? StudioTheme.accentGreen : (enabled ? StudioTheme.accentAmber : StudioTheme.muted)
        let actionTitle = live ? "Details" : (enabled ? "Set up" : "Manage")

        return HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.softFill)
                    .frame(width: 38, height: 38)
                ProviderIconView(provider: provider, size: 22)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(providerDetail(provider, live: live, enabled: enabled))
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            StudioPill(text: pillText, color: pillColor)

            Button(actionTitle) {
                model.leaveOnboarding(for: .provider(provider), step: .providers)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("onboarding-provider-\(provider.rawValue)")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudioTheme.softFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder.opacity(0.8), lineWidth: 0.7)
        )
    }

    private func providerDetail(_ provider: TrackedProvider, live: Bool, enabled: Bool) -> String {
        if live {
            if let source = model.result(for: provider)?.source, source != .unavailable {
                return "Reading via \(source.rawValue)"
            }
            return "Connected and up to date"
        }
        if !enabled {
            return "Hidden in widgets and the menu bar."
        }
        return "Open the short setup steps to connect \(provider.displayName)."
    }
}

private struct OnboardingMenuBarStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            OnboardingStepHeading(
                title: "Pin quotas to the menu bar",
                detail: "Keep session and weekly pace one click away in the macOS menu bar."
            )

            menuBarPreview

            VStack(spacing: 0) {
                OnboardingToggleRow(
                    title: "Show AgentPace in the menu bar",
                    detail: "Click the item to open a popover with every enabled account.",
                    isOn: Binding(
                        get: { model.menuBarPrefs.enabled },
                        set: { newValue in
                            model.menuBarPrefs.enabled = newValue
                            model.saveMenuBarPrefs()
                        }
                    )
                )

                Divider().opacity(0.55)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Menu bar style")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(StudioTheme.ink)
                        Text(menuBarStyleDescription)
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    Picker("Menu bar style", selection: Binding(
                        get: { model.menuBarPrefs.style },
                        set: { newStyle in
                            model.menuBarPrefs.style = newStyle
                            model.saveMenuBarPrefs()
                        }
                    )) {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            Text(onboardingMenuBarStyleTitle(style)).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 246)
                }
                .padding(.vertical, 11)
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.9)
            )

            Text("You can adjust pace signs, colors, and pinned accounts anytime in Menu Bar settings.")
                .font(.system(size: 11))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var menuBarPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("LIVE PREVIEW")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(StudioTheme.muted)
                Spacer(minLength: 4)
                Text(model.menuBarPrefs.enabled ? "Visible in the menu bar" : "Hidden (turn on below)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(model.menuBarPrefs.enabled ? StudioTheme.accentGreen : StudioTheme.muted)
            }

            HStack(spacing: 12) {
                Text("11:42")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))

                Spacer(minLength: 8)

                previewImage
                    .opacity(model.menuBarPrefs.enabled ? 1 : 0.35)

                Image(systemName: "wifi")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.82))
                Image(systemName: "battery.75")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(red: 0.09, green: 0.14, blue: 0.15))
            )
        }
    }

    @ViewBuilder
    private var previewImage: some View {
        if onboardingMenuBarShowsAllAccounts(model.menuBarPrefs.style) {
            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            }
        } else if let quota = model.menuBarQuota {
            Image(
                nsImage: MenuBarLabelRenderer.render(
                    quota: quota,
                    prefs: model.menuBarPrefs,
                    displaySettings: model.displaySettings,
                    now: model.clockNow,
                    forDarkBackground: true
                )
            )
            .interpolation(.high)
        } else {
            Text("--")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private var menuBarStyleDescription: String {
        switch model.menuBarPrefs.style.rawValue {
        case MenuBarDisplayStyle.stackedTwoLine.rawValue:
            return "Session and weekly quotas on two lines."
        case MenuBarDisplayStyle.singleLine.rawValue:
            return "Both windows on a single line."
        case MenuBarDisplayStyle.iconOnly.rawValue:
            return "AgentPace icon only. Hover for details."
        default:
            return "App icon that opens the all-accounts list."
        }
    }
}

private struct OnboardingBackgroundStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            OnboardingStepHeading(
                title: "Keep quotas fresh",
                detail: "Let AgentPace update in the background so widgets and the menu bar stay current even when the window is closed."
            )

            VStack(spacing: 0) {
                OnboardingToggleRow(
                    title: "Background auto-sync",
                    detail: model.launchAgentInstalled
                        ? "Launch agent runs every \(model.generalPrefs.refreshInterval.label)."
                        : "Off. Quotas refresh only while AgentPace is open.",
                    isOn: Binding(
                        get: { model.launchAgentInstalled },
                        set: { newValue in
                            if newValue != model.launchAgentInstalled {
                                model.toggleLaunchAgent()
                            }
                        }
                    )
                )

                Divider().opacity(0.55)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Refresh interval")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(StudioTheme.ink)
                        Text("Used by both in-app polling and background sync.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 12)

                    Picker("Refresh interval", selection: Binding(
                        get: { model.generalPrefs.refreshInterval },
                        set: { newInterval in
                            model.generalPrefs.refreshInterval = newInterval
                            model.saveGeneralPrefs()
                        }
                    )) {
                        ForEach(RefreshIntervalOption.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 92)
                }
                .padding(.vertical, 11)

                Divider().opacity(0.55)

                OnboardingToggleRow(
                    title: "Start AgentPace at login",
                    detail: "Open automatically when you sign in to your Mac.",
                    isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.9)
            )

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioTheme.accentGreen)
                    .padding(.top, 1)
                Text("Low Power Mode throttle is on by default: background syncs slow to once every 30 minutes when macOS saves power.")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct OnboardingFinishStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        let liveCount = TrackedProvider.allCases.filter { model.isProviderLive($0) }.count
        let enabledCount = model.enabledProviderCount

        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(StudioTheme.brandGradient)
                        .frame(width: 52, height: 52)
                    Image(systemName: "checkmark")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("You're all set")
                        .font(.system(size: 25, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(StudioTheme.ink)
                    Text("AgentPace is ready. You can change any of these settings later.")
                        .font(.system(size: 13))
                        .foregroundStyle(StudioTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 0) {
                summaryRow(
                    icon: "antenna.radiowaves.left.and.right",
                    tint: StudioTheme.accentGreen,
                    title: "Providers",
                    value: providerSummary(liveCount: liveCount, enabledCount: enabledCount)
                )
                Divider().opacity(0.55)
                summaryRow(
                    icon: "menubar.rectangle",
                    tint: StudioTheme.accentBlue,
                    title: "Menu bar",
                    value: model.menuBarPrefs.enabled
                        ? "On · \(onboardingMenuBarStyleTitle(model.menuBarPrefs.style))"
                        : "Off"
                )
                Divider().opacity(0.55)
                summaryRow(
                    icon: "clock.arrow.2.circlepath",
                    tint: StudioTheme.accentAmber,
                    title: "Background sync",
                    value: model.launchAgentInstalled
                        ? "Every \(model.generalPrefs.refreshInterval.label)"
                        : "Off · refreshes while open"
                )
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.9)
            )

            widgetCallout

            Text("You can replay this guide anytime from General → Setup guide.")
                .font(.system(size: 11))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func providerSummary(liveCount: Int, enabledCount: Int) -> String {
        if liveCount > 0 {
            return "\(liveCount) live · \(enabledCount) enabled"
        }
        if enabledCount > 0 {
            return "\(enabledCount) enabled · set up anytime"
        }
        return "None enabled"
    }

    private func summaryRow(icon: String, tint: Color, title: String, value: String) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.14))
                    .frame(width: 26, height: 26)
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(StudioTheme.ink)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioTheme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.vertical, 9)
    }

    private var widgetCallout: some View {
        HStack(alignment: .center, spacing: 11) {
            StudioIconTile(
                systemImage: "square.grid.2x2.fill",
                gradient: [StudioTheme.accentBlue, StudioTheme.accentIndigo],
                size: 34,
                radius: 9
            )
            VStack(alignment: .leading, spacing: 2) {
                Text("Add a widget to Notification Center")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text("Open Notification Center → Edit Widgets → search “AgentPace”.")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Open Widgets") {
                model.completeOnboarding(destination: .widgets)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityIdentifier("onboarding-open-widgets")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudioTheme.softFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder.opacity(0.8), lineWidth: 0.7)
        )
    }
}

// MARK: - Shared Onboarding Controls

private struct OnboardingToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(StudioTheme.ink)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 11)
    }
}

private func onboardingMenuBarStyleTitle(_ style: MenuBarDisplayStyle) -> String {
    switch style.rawValue {
    case MenuBarDisplayStyle.stackedTwoLine.rawValue: return "Stacked"
    case MenuBarDisplayStyle.singleLine.rawValue: return "Compact"
    case MenuBarDisplayStyle.iconOnly.rawValue: return "Icon"
    default: return "All accounts"
    }
}

private func onboardingMenuBarShowsAllAccounts(_ style: MenuBarDisplayStyle) -> Bool {
    let known = [
        MenuBarDisplayStyle.stackedTwoLine.rawValue,
        MenuBarDisplayStyle.singleLine.rawValue,
        MenuBarDisplayStyle.iconOnly.rawValue,
    ]
    return !known.contains(style.rawValue)
}
