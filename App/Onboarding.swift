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
        case .finish: return "Finish setup"
        }
    }

    var icon: String {
        switch self {
        case .welcome: return "sparkles"
        case .providers: return "link"
        case .menuBar: return "menubar.rectangle"
        case .background: return "clock.arrow.2.circlepath"
        case .finish: return "checkmark.seal.fill"
        }
    }
}

struct OnboardingProgress: Codable, Sendable, Equatable, DefaultsStorable {
    var status: OnboardingStatus
    var step: OnboardingStep

    init(status: OnboardingStatus = .notStarted, step: OnboardingStep = .welcome) {
        self.status = status
        self.step = step
    }

    static let defaultsKey = "agentpace.onboarding.v1"
    static var defaultInstance: OnboardingProgress { OnboardingProgress() }
}

/// Presentation preferences kept separate from progress so dismissing the sidebar
/// reminder never loses the user's saved step.
struct OnboardingPreferences: Codable, Sendable, Equatable, DefaultsStorable {
    var hidesSidebarResumeCard: Bool

    init(hidesSidebarResumeCard: Bool = false) {
        self.hidesSidebarResumeCard = hidesSidebarResumeCard
    }

    static let defaultsKey = "agentpace.onboardingPrefs.v1"
    static var defaultInstance: OnboardingPreferences { OnboardingPreferences() }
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
        guard !isOnboardingPresented, !onboardingPrefs.hidesSidebarResumeCard else { return false }
        return onboarding.status == .skipped || onboarding.status == .inProgress
    }

    private static let onboardingResumeSettingsPath = "Settings › General › Setup guide"

    var onboardingResumeInstructions: String {
        let path = Self.onboardingResumeSettingsPath
        if onboardingPrefs.hidesSidebarResumeCard {
            return "Resume in \(path)."
        }
        return "Resume in the sidebar or \(path)."
    }

    var onboardingProviderResumeInstructions: String {
        let settingsAction = "Resume Guide in \(Self.onboardingResumeSettingsPath)"
        if onboardingPrefs.hidesSidebarResumeCard {
            return "After opening a provider, choose \(settingsAction) to return here."
        }
        return "After opening a provider, choose Continue setup guide in the sidebar or \(settingsAction)."
    }

    var onboardingStatusSummary: String {
        let location = "Step \(onboardingStepNumber) of \(onboardingTotalSteps): \(onboarding.step.title)"
        let hiddenNote = onboardingPrefs.hidesSidebarResumeCard ? " Hidden from sidebar." : ""
        switch onboarding.status {
        case .notStarted:
            return "Walk through providers, the menu bar, background sync, and widgets."
        case .inProgress:
            return "Paused at \(location). Resume whenever you want." + hiddenNote
        case .skipped:
            return "Skipped at \(location). Resume whenever you want." + hiddenNote
        case .completed:
            return "You can open the setup guide again anytime."
        }
    }

    /// Hides the sidebar reminder without changing saved progress.
    func hideOnboardingResumeCard() {
        onboardingPrefs.hidesSidebarResumeCard = true
        onboardingPrefs.saveToDefaults()
        showToast("Setup guide hidden. \(onboardingResumeInstructions)")
    }

    func showOnboardingResumeCard() {
        onboardingPrefs.hidesSidebarResumeCard = false
        onboardingPrefs.saveToDefaults()
        showToast("Setup guide shown in sidebar")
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
            completeOnboarding(destination: .overview)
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

// MARK: - Onboarding Visual System

private enum OnboardingTheme {
    static let rail = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.935, green: 0.946, blue: 0.969, alpha: 1),
        dark: NSColor(calibratedRed: 0.049, green: 0.059, blue: 0.082, alpha: 1)
    )

    static let content = Color.studioAdaptive(
        light: NSColor(calibratedWhite: 1.0, alpha: 1),
        dark: NSColor(calibratedRed: 0.093, green: 0.105, blue: 0.137, alpha: 1)
    )

    static let card = Color.studioAdaptive(
        light: NSColor(calibratedWhite: 1.0, alpha: 1),
        dark: NSColor(calibratedRed: 0.126, green: 0.144, blue: 0.184, alpha: 1)
    )

    static let inset = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.953, green: 0.963, blue: 0.981, alpha: 1),
        dark: NSColor(calibratedRed: 0.158, green: 0.178, blue: 0.224, alpha: 1)
    )

    static let border = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.16, alpha: 0.10),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.10)
    )

    static let borderStrong = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.10, green: 0.12, blue: 0.16, alpha: 0.17),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.17)
    )

    static let ink = StudioTheme.ink
    static let muted = StudioTheme.sub
    static let green = StudioTheme.accentGreen
    static let blue = StudioTheme.accentBlue
    static let amber = StudioTheme.accentAmber

    static let brandGradient = StudioTheme.brandGradient

    // Fixed action colors keep white button glyphs readable in both appearances.
    static let actionTeal = Color(red: 0.067, green: 0.400, blue: 0.384)
    static let actionBlue = Color(red: 0.114, green: 0.349, blue: 0.584)
    static let finishGreen = Color(red: 0.050, green: 0.480, blue: 0.360)

    static let actionGradient = LinearGradient(
        colors: [actionTeal, actionBlue],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Onboarding Overlay

struct OnboardingOverlay: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                backdrop

                panel
                    .frame(
                        width: max(760, min(1000, proxy.size.width - 48)),
                        height: max(560, min(584, proxy.size.height - 48))
                    )
                    .scaleEffect((appeared || SnapshotRendering.isActive) ? 1 : 0.965)
                    .opacity((appeared || SnapshotRendering.isActive) ? 1 : 0)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                    appeared = true
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AgentPace setup guide")
    }

    private var backdrop: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.62 : 0.42)
            RadialGradient(
                colors: [
                    OnboardingTheme.blue.opacity(colorScheme == .dark ? 0.18 : 0.12),
                    Color.clear,
                ],
                center: .center,
                startRadius: 40,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { }
    }

    private var panel: some View {
        HStack(spacing: 0) {
            OnboardingStepRail(model: model)
            OnboardingStepContent(model: model)
        }
        .background {
            ZStack {
                OnboardingTheme.content
                RadialGradient(
                    colors: [OnboardingTheme.blue.opacity(0.08), Color.clear],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 540
                )
                RadialGradient(
                    colors: [OnboardingTheme.green.opacity(0.06), Color.clear],
                    center: .bottomLeading,
                    startRadius: 20,
                    endRadius: 400
                )
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(OnboardingTheme.borderStrong, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.56 : 0.28), radius: 48, y: 24)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.10), radius: 8, y: 2)
    }
}

// MARK: - Step Rail

private struct OnboardingStepRail: View {
    @ObservedObject var model: StudioViewModel
    @State private var hoveredStep: OnboardingStep?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            brandHeader
                .padding(.bottom, 26)

            progressHeader
                .padding(.bottom, 8)

            progressBar
                .padding(.bottom, 22)

            VStack(spacing: 6) {
                ForEach(OnboardingStep.allCases) { step in
                    railStep(step)
                }
            }

            Spacer(minLength: 16)

            Text(model.onboardingResumeInstructions)
                .font(.system(size: 11))
                .foregroundStyle(OnboardingTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 252, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                OnboardingTheme.rail
                LinearGradient(
                    colors: [
                        OnboardingTheme.green.opacity(0.08),
                        Color.clear,
                        OnboardingTheme.blue.opacity(0.07),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(OnboardingTheme.border)
                .frame(width: 1)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 11) {
            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            } else {
                StudioIconTile(
                    systemImage: "sparkles",
                    gradient: [OnboardingTheme.actionTeal, OnboardingTheme.actionBlue],
                    size: 36,
                    radius: 9
                )
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text("Agent")
                        .foregroundStyle(OnboardingTheme.ink)
                    Text("Pace")
                        .foregroundStyle(OnboardingTheme.green)
                }
                .font(.system(size: 16, weight: .bold))
                .tracking(-0.3)

                Text("Setup guide")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(OnboardingTheme.muted)
            }
            Spacer(minLength: 0)
        }
    }

    private var progressHeader: some View {
        Text("Step \(model.onboardingStepNumber) of \(model.onboardingTotalSteps)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(OnboardingTheme.muted)
    }

    private var progressBar: some View {
        HStack(spacing: 5) {
            ForEach(0..<model.onboardingTotalSteps, id: \.self) { index in
                Capsule()
                    .fill(
                        index <= model.onboardingStepIndex
                            ? AnyShapeStyle(OnboardingTheme.brandGradient)
                            : AnyShapeStyle(OnboardingTheme.inset)
                    )
                    .frame(height: 4)
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                index <= model.onboardingStepIndex ? Color.clear : OnboardingTheme.border,
                                lineWidth: 0.6
                            )
                    )
                    .animation(.easeInOut(duration: 0.25), value: model.onboardingStepIndex)
            }
        }
    }

    private func railStep(_ step: OnboardingStep) -> some View {
        let isCurrent = model.onboarding.step == step
        let isHovered = hoveredStep == step

        return Button {
            withAnimation(.easeInOut(duration: 0.22)) {
                model.goToOnboardingStep(step)
            }
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isCurrent ? AnyShapeStyle(OnboardingTheme.actionGradient) : AnyShapeStyle(OnboardingTheme.inset))
                        .frame(width: 30, height: 30)

                    Image(systemName: step.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isCurrent ? .white : OnboardingTheme.muted)
                        .accessibilityHidden(true)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(
                            isCurrent ? Color.white.opacity(0.18) : OnboardingTheme.border,
                            lineWidth: 0.8
                        )
                )
                .shadow(color: isCurrent ? OnboardingTheme.blue.opacity(0.28) : Color.clear, radius: 5, y: 2)

                Text(step.title)
                    .font(.system(size: 12.5, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(isCurrent ? OnboardingTheme.ink : OnboardingTheme.muted)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isCurrent {
                    Circle()
                        .fill(OnboardingTheme.blue)
                        .frame(width: 6, height: 6)
                        .shadow(color: OnboardingTheme.blue.opacity(0.5), radius: 3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        isCurrent
                            ? StudioTheme.selectionFill
                            : (isHovered ? OnboardingTheme.inset.opacity(0.75) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isCurrent ? StudioTheme.selectionBorder : Color.clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredStep = hovering ? step : (hoveredStep == step ? nil : hoveredStep)
        }
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("onboarding-step-\(step.rawValue)")
    }
}

// MARK: - Step Content Shell

private struct OnboardingStepContent: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Spacer()
                OnboardingSkipButton(resumeInstructions: model.onboardingResumeInstructions) {
                    model.skipOnboarding()
                }
            }
            .padding(.bottom, 14)

            stepBody
                .id(model.onboarding.step)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))

            Spacer(minLength: 12)

            footer
        }
        .padding(.horizontal, 32)
        .padding(.top, 24)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.22), value: model.onboarding.step)
    }

    @ViewBuilder
    private var stepBody: some View {
        switch model.onboarding.step {
        case .welcome:
            OnboardingWelcomeStep(model: model)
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
                    withAnimation(.easeInOut(duration: 0.22)) {
                        model.goBackOnboarding()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("Back")
                    }
                }
                .buttonStyle(OnboardingSecondaryButtonStyle())
                .accessibilityIdentifier("onboarding-back")
            } else {
                Text("Press Return to continue")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(OnboardingTheme.muted)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(.easeInOut(duration: 0.22)) {
                    model.advanceOnboarding()
                }
            } label: {
                HStack(spacing: 7) {
                    Text(primaryButtonTitle)
                    Image(systemName: model.onboarding.step == .finish ? "checkmark" : "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                }
            }
            .buttonStyle(OnboardingPrimaryButtonStyle(colors: primaryButtonColors))
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding-primary")
        }
    }

    private var primaryButtonTitle: String {
        switch model.onboarding.step {
        case .welcome: return "Find providers"
        case .providers: return "Menu bar options"
        case .menuBar: return "Refresh options"
        case .background: return "Review setup"
        case .finish: return "Open Overview"
        }
    }

    private var primaryButtonColors: [Color] {
        if model.onboarding.step == .finish {
            return [OnboardingTheme.finishGreen, OnboardingTheme.actionBlue]
        }
        return [OnboardingTheme.actionTeal, OnboardingTheme.actionBlue]
    }
}

private struct OnboardingSkipButton: View {
    let resumeInstructions: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Text("Finish later")
                OnboardingKeycap(text: "esc")
                    .accessibilityHidden(true)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(hovering ? OnboardingTheme.ink : OnboardingTheme.muted)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? OnboardingTheme.inset : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut(.cancelAction)
        .help("Save this step. \(resumeInstructions)")
        .accessibilityIdentifier("onboarding-skip")
    }
}

// MARK: - Shared Headings & Controls

private struct OnboardingStepHeading: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 28, weight: .bold))
                .tracking(-0.6)
                .foregroundStyle(OnboardingTheme.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(OnboardingTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2.5)
        }
    }
}

private struct OnboardingKeycap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(OnboardingTheme.muted)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(OnboardingTheme.inset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .strokeBorder(OnboardingTheme.border, lineWidth: 0.8)
            )
    }
}

private struct OnboardingPrimaryButtonStyle: ButtonStyle {
    let colors: [Color]

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colors,
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
            )
            .shadow(
                color: colors[0].opacity(configuration.isPressed ? 0.16 : 0.34),
                radius: configuration.isPressed ? 4 : 11,
                y: configuration.isPressed ? 1 : 5
            )
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct OnboardingSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(OnboardingTheme.ink.opacity(configuration.isPressed ? 0.65 : 0.86))
            .padding(.horizontal, 15)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(OnboardingTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(OnboardingTheme.borderStrong, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(configuration.isPressed ? 0.02 : 0.06), radius: 4, y: 1)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct OnboardingSmallButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(OnboardingTheme.ink.opacity(configuration.isPressed ? 0.65 : 0.86))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(OnboardingTheme.inset)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(OnboardingTheme.border, lineWidth: 0.8)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct OnboardingSettingRow<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(0.13))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(OnboardingTheme.ink)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(OnboardingTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            trailing()
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Step 1: Welcome

private struct OnboardingWelcomeStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 14) {
                welcomeIcon

                OnboardingStepHeading(
                    title: "Keep track of your AI quota",
                    detail: "See what’s left for each account and when it refills. Start by finding the providers you already use."
                )
            }

            OnboardingWelcomePreview(model: model)
        }
    }

    private var welcomeIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(OnboardingTheme.brandGradient)
                .frame(width: 62, height: 62)
                .blur(radius: 14)
                .opacity(0.35)

            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(OnboardingTheme.green)
                    .frame(width: 58, height: 58)
            }
        }
    }
}

private struct OnboardingWelcomePreview: View {
    @ObservedObject var model: StudioViewModel

    private var preview: (quota: ProviderQuota?, isSample: Bool) {
        let now = model.clockNow
        if model.liveSnapshot.isLiveData {
            let snapshot = model.liveSnapshot.projected(at: now)
            if let quota = snapshot.quota(for: .codex) ?? snapshot.orderedProviders.first,
               !StudioAccountQuota(quota, model: model).isStale(at: now),
               quota.isKnown(quota.session, at: now), quota.isKnown(quota.weekly, at: now) {
                return (quota, false)
            }
        }
        let demo = PaceSnapshot.demo(.realistic, now: now)
        let quota = demo.quota(for: .codex) ?? demo.orderedProviders.first
        return (quota, quota != nil)
    }

    private var previewBarSettings: WidgetDisplaySettings {
        var settings = model.displaySettings
        settings.showWorkdayTicks = true
        settings.showWarningMarkers = true
        settings.showPaceTick = true
        return settings
    }

    var body: some View {
        let illustration = preview
        let palette = PacePalette(
            colorScheme: .dark,
            theme: model.displaySettings.colorTheme,
            settings: model.displaySettings
        )

        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(StageBackdrop.sequoia.gradient)

            GeometryReader { proxy in
                ZStack {
                    Circle()
                        .fill(OnboardingTheme.green.opacity(0.22))
                        .frame(width: 170, height: 170)
                        .blur(radius: 55)
                        .position(x: proxy.size.width - 70, y: 10)
                    Circle()
                        .fill(OnboardingTheme.blue.opacity(0.22))
                        .frame(width: 170, height: 170)
                        .blur(radius: 55)
                        .position(x: 70, y: proxy.size.height + 10)
                }
            }

            VStack(spacing: 10) {
                menuStrip(quota: illustration.quota, isSample: illustration.isSample)
                widgetCard(quota: illustration.quota, palette: palette)
            }
            .padding(13)
        }
        .frame(height: 188)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 18, y: 8)
    }

    private func menuStrip(quota: ProviderQuota?, isSample: Bool) -> some View {
        HStack(spacing: 7) {
            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }

            Text("AgentPace")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))

            Spacer(minLength: 8)
                .overlay(alignment: .trailing) {
                    if isSample {
                        Text("Sample data")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .fixedSize()
                    }
                }

            if let quota {
                Image(
                    nsImage: MenuBarLabelRenderer.render(
                        quota: quota,
                        prefs: previewPrefs(for: quota),
                        displaySettings: model.displaySettings,
                        now: model.clockNow,
                        forDarkBackground: true
                    )
                )
                .interpolation(.high)
                .fixedSize()
            }

            Image(systemName: "wifi")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
            Image(systemName: "battery.75")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.78))
            Text("11:42")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.black.opacity(0.26))
        )
    }

    private func previewPrefs(for quota: ProviderQuota) -> MenuBarPreferences {
        var prefs = MenuBarPreferences()
        prefs.selectedProvider = quota.provider
        prefs.selectedAccountIDRaw = quota.accountID
        return prefs
    }

    @ViewBuilder
    private func widgetCard(quota: ProviderQuota?, palette: PacePalette) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let quota {
                let status = widgetStatus(for: quota)

                HStack(spacing: 8) {
                    ProviderIconView(provider: quota.provider, size: 19)
                    Text(quota.displayTitle)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 4)
                    Text(status.title)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(status.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(status.color.opacity(0.18)))
                }

                HStack(alignment: .top, spacing: 12) {
                    previewMetric(
                        quota.session,
                        label: "Session",
                        provider: quota.provider,
                        palette: palette
                    )

                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 1, height: 58)

                    previewMetric(
                        quota.weekly,
                        label: "Weekly",
                        provider: quota.provider,
                        palette: palette
                    )
                }
            } else {
                Text("Live quotas will appear here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), lineWidth: 0.8)
        )
    }

    private func previewMetric(
        _ window: QuotaWindowMetrics,
        label: String,
        provider: TrackedProvider,
        palette: PacePalette
    ) -> some View {
        let settings = previewBarSettings
        let percent = window.displayedRoundedPercent(showUsed: settings.showUsedPercent)

        return VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.58))

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                RollingNumber(value: percent, suffix: "%",
                              font: .system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(settings.showUsedPercent ? "used" : "left")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }

            PaceTickBarView(
                metrics: window,
                provider: provider,
                settings: settings,
                palette: palette,
                now: model.clockNow,
                height: 6
            )

            Text("Resets in \(window.countdownString(from: model.clockNow))")
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func widgetStatus(for quota: ProviderQuota) -> (title: String, color: Color) {
        let schedule = model.displaySettings.paceSchedule
        let statuses = [
            quota.session.status(at: model.clockNow, schedule: schedule),
            quota.weekly.status(at: model.clockNow, schedule: schedule),
        ]

        if statuses.contains(.hot) {
            return ("Over pace", Color(red: 0.98, green: 0.52, blue: 0.48))
        }
        if statuses.contains(.pace) {
            return ("On pace", Color(red: 0.52, green: 0.72, blue: 1.0))
        }
        return ("In reserve", Color(red: 0.42, green: 0.86, blue: 0.63))
    }
}

// MARK: - Step 2: Providers

private struct OnboardingProvidersStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        let liveCount = TrackedProvider.primaryThree.filter { model.isProviderLive($0) }.count

        VStack(alignment: .leading, spacing: 14) {
            OnboardingStepHeading(
                title: "Connect your providers",
                detail: "Connect a provider now or continue and set it up later in Providers."
            )

            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(liveCount > 0 ? OnboardingTheme.green : OnboardingTheme.amber)
                        .frame(width: 7, height: 7)
                    Text("\(liveCount) of 3 with quota readings")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(OnboardingTheme.ink.opacity(0.8))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(OnboardingTheme.inset))
                .overlay(Capsule().strokeBorder(OnboardingTheme.border, lineWidth: 0.8))

                Spacer(minLength: 8)

                Button {
                    Task { await model.refreshNow(forceReload: true) }
                } label: {
                    HStack(spacing: 6) {
                        if model.isSyncing {
                            ProgressView()
                                .controlSize(.mini)
                                .frame(width: 14)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 14)
                        }
                        Text("Check for quotas")
                            .opacity(model.isSyncing ? 0 : 1)
                            .overlay {
                                if model.isSyncing { Text("Checking…") }
                            }
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(OnboardingTheme.blue)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(OnboardingTheme.inset))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(OnboardingTheme.border, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.isSyncing ? "Checking for quotas" : "Check for quotas")
                .disabled(model.isSyncing)
            }

            HStack(alignment: .top, spacing: 10) {
                ForEach(TrackedProvider.primaryThree) { provider in
                    OnboardingProviderCard(model: model, provider: provider)
                }
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(OnboardingTheme.muted)
                    .padding(.top, 1)
                Text(model.onboardingProviderResumeInstructions)
                    .font(.system(size: 11))
                    .foregroundStyle(OnboardingTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct OnboardingProviderCard: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    @State private var hovering = false

    var body: some View {
        let live = model.isProviderLive(provider)
        let enabled = model.displaySettings.isProviderEnabled(provider)
        let pillText = live ? "Live" : (enabled ? "Needs setup" : "Off")
        let pillColor = live ? OnboardingTheme.green : (enabled ? OnboardingTheme.amber : OnboardingTheme.muted)
        let actionTitle = live ? "Details" : (enabled ? "Set up" : "Manage")

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(provider.accentColor.opacity(0.12))
                        .frame(width: 42, height: 42)
                    ProviderIconView(provider: provider, size: 24)
                }

                Spacer(minLength: 6)

                HStack(spacing: 4) {
                    if live {
                        Circle()
                            .fill(pillColor)
                            .frame(width: 5.5, height: 5.5)
                    }
                    Text(pillText)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(pillColor)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(pillColor.opacity(0.12)))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(provider.displayName)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(OnboardingTheme.ink)
                Text(providerDetail(live: live, enabled: enabled))
                    .font(.system(size: 10.5))
                    .foregroundStyle(OnboardingTheme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Button {
                model.leaveOnboarding(for: .provider(provider), step: .providers)
            } label: {
                HStack(spacing: 5) {
                    Text(actionTitle)
                    Spacer(minLength: 0)
                    Image(systemName: live ? "chevron.right" : "arrow.right")
                        .font(.system(size: 9, weight: .bold))
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(live ? OnboardingTheme.ink.opacity(0.78) : OnboardingTheme.blue)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(OnboardingTheme.inset)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(hovering ? StudioTheme.selectionBorder : OnboardingTheme.border, lineWidth: 0.8)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(live ? "View \(provider.displayName) details" : "\(actionTitle) \(provider.displayName)")
            .accessibilityIdentifier("onboarding-provider-\(provider.rawValue)")
        }
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 184, maxHeight: 184, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(OnboardingTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    hovering
                        ? OnboardingTheme.blue.opacity(0.45)
                        : (live ? OnboardingTheme.green.opacity(0.24) : OnboardingTheme.border),
                    lineWidth: hovering ? 1.2 : 1
                )
        )
        .shadow(color: Color.black.opacity(hovering ? 0.12 : 0.05), radius: hovering ? 14 : 8, y: hovering ? 5 : 2)
        .offset(y: hovering ? -1 : 0)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .onHover { hovering = $0 }
    }

    private func providerDetail(live: Bool, enabled: Bool) -> String {
        if live {
            if let source = model.result(for: provider)?.source, source != .unavailable {
                let raw = source.rawValue
                let label = raw.prefix(1).lowercased() + String(raw.dropFirst())
                return "Connected via \(label)."
            }
            return "Connected and up to date."
        }
        if !enabled {
            return "Hidden in widgets and the menu bar."
        }
        switch provider.rawValue {
        case "codex":
            return "Run codex login to connect."
        case "claude":
            return "Open Claude Code or connect the local hook."
        case "antigravity":
            return "Run agy login to connect."
        default:
            return provider.isCustom ? "Add a drop-in JSON file to connect this provider." : "Open setup to connect this provider."
        }
    }
}

// MARK: - Step 3: Menu Bar

private struct OnboardingMenuBarStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OnboardingStepHeading(
                title: "Choose your menu bar view",
                detail: "Choose a style or turn off the menu bar item."
            )

            menuBarPreview

            VStack(spacing: 0) {
                OnboardingSettingRow(
                    icon: "menubar.rectangle",
                    tint: OnboardingTheme.blue,
                    title: "Show AgentPace in the menu bar",
                    detail: "Click the item to open the quota popover."
                ) {
                    Toggle("Show AgentPace in the menu bar", isOn: menuBarEnabledBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Divider()
                    .overlay(OnboardingTheme.border)

                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("Menu bar style")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(OnboardingTheme.ink)
                        Spacer(minLength: 8)
                        Text(onboardingMenuBarStyleSummary(model.menuBarPrefs.style))
                            .font(.system(size: 10.5))
                            .foregroundStyle(OnboardingTheme.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                        ],
                        spacing: 8
                    ) {
                        ForEach(MenuBarDisplayStyle.allCases) { style in
                            OnboardingStyleTile(
                                style: style,
                                selected: model.menuBarPrefs.style == style
                            ) {
                                selectStyle(style)
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(OnboardingTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(OnboardingTheme.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)

        }
    }

    private var menuBarEnabledBinding: Binding<Bool> {
        Binding(
            get: { model.menuBarPrefs.enabled },
            set: { newValue in
                model.menuBarPrefs.enabled = newValue
                model.saveMenuBarPrefs()
            }
        )
    }

    private func selectStyle(_ style: MenuBarDisplayStyle) {
        guard model.menuBarPrefs.style != style else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            model.menuBarPrefs.style = style
            model.saveMenuBarPrefs()
        }
    }

    private var menuBarPreview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    if let icon = studioAppIcon() {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 14, height: 14)
                            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                    Text("AgentPace")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }

                Spacer(minLength: 8)

                previewImage
                    .opacity(model.menuBarPrefs.enabled ? 1 : 0.32)

                Image(systemName: "wifi")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                Image(systemName: "battery.75")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.8))
                Text("11:42")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.88))
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Color.black.opacity(0.28))

            HStack(spacing: 6) {
                Image(systemName: model.menuBarPrefs.enabled ? "checkmark.circle.fill" : "eye.slash.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(model.menuBarPrefs.enabled ? OnboardingTheme.green : Color.white.opacity(0.62))
                Text(model.menuBarPrefs.enabled ? "Menu bar item is visible" : "Menu bar item is hidden")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                Spacer(minLength: 8)
                Text("LIVE PREVIEW")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 14)
            .frame(height: 28)
        }
        .background(StageBackdrop.sequoia.gradient)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.13), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 14, y: 6)
    }

    @ViewBuilder
    private var previewImage: some View {
        if model.menuBarPrefs.style.usesAppIcon {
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
        } else if model.menuBarPrefs.style.isMultiAccountPace {
            let presentation = model.menuBarPaceDotsPresentation(isDark: true)
            Image(
                nsImage: MenuBarLabelRenderer.renderMultiAccountPaceDots(
                    entries: presentation.entries,
                    prefs: model.menuBarPrefs,
                    displaySettings: model.displaySettings,
                    now: model.clockNow,
                    forDarkBackground: true
                )
            )
            .interpolation(.high)
        } else if let quota = model.menuBarQuota {
            let label = model.menuBarLabelPresentation(for: quota, isDark: true)
            Image(
                nsImage: MenuBarLabelRenderer.render(
                    quota: quota,
                    prefs: label.preferences,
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
}

private struct OnboardingStyleTile: View {
    let style: MenuBarDisplayStyle
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? OnboardingTheme.blue.opacity(0.14) : OnboardingTheme.inset)
                        .frame(width: 28, height: 28)
                    Image(systemName: onboardingMenuBarStyleSymbol(style))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(selected ? OnboardingTheme.blue : OnboardingTheme.muted)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(onboardingMenuBarStyleTitle(style))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(OnboardingTheme.ink)
                    Text(onboardingMenuBarStyleDetail(style))
                        .font(.system(size: 9.5))
                        .foregroundStyle(OnboardingTheme.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                ZStack {
                    Circle()
                        .fill(selected ? OnboardingTheme.actionBlue : Color.clear)
                        .frame(width: 15, height: 15)
                    Circle()
                        .strokeBorder(selected ? Color.clear : OnboardingTheme.borderStrong, lineWidth: 1)
                        .frame(width: 15, height: 15)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        selected
                            ? StudioTheme.selectionFill
                            : (hovering ? OnboardingTheme.inset.opacity(0.65) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        selected
                            ? StudioTheme.selectionBorder
                            : (hovering ? OnboardingTheme.borderStrong : OnboardingTheme.border.opacity(0.65)),
                        lineWidth: selected ? 1.2 : 0.8
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(onboardingMenuBarStyleTitle(style)): \(onboardingMenuBarStyleDetail(style))")
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }
}

// MARK: - Step 4: Background Sync

private struct OnboardingBackgroundStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            OnboardingStepHeading(
                title: "Choose when quotas refresh",
                detail: "Background sync can refresh quotas even when you quit AgentPace."
            )

            VStack(spacing: 0) {
                OnboardingSettingRow(
                    icon: "bolt.fill",
                    tint: OnboardingTheme.amber,
                    title: "Background auto-sync",
                    detail: model.launchAgentInstalled
                        ? "Can refresh quotas while the app is closed."
                        : "Off. Quotas refresh only while AgentPace is open."
                ) {
                    Toggle("Background auto-sync", isOn: autoSyncBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                Divider()
                    .overlay(OnboardingTheme.border)

                OnboardingSettingRow(
                    icon: "timer",
                    tint: OnboardingTheme.blue,
                    title: "Refresh interval",
                    detail: "Used by in-app polling and background sync."
                ) {
                    refreshIntervalControl
                }

                Divider()
                    .overlay(OnboardingTheme.border)

                OnboardingSettingRow(
                    icon: "power",
                    tint: OnboardingTheme.green,
                    title: "Start AgentPace at login",
                    detail: "Open automatically when you sign in to your Mac."
                ) {
                    Toggle("Start AgentPace at login", isOn: launchAtLoginBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(OnboardingTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(OnboardingTheme.border, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)

            lowPowerBanner
        }
    }

    private var autoSyncBinding: Binding<Bool> {
        Binding(
            get: { model.launchAgentInstalled },
            set: { newValue in
                if newValue != model.launchAgentInstalled {
                    model.toggleLaunchAgent()
                }
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { model.launchAtLogin },
            set: { model.setLaunchAtLogin($0) }
        )
    }

    private var refreshIntervalControl: some View {
        HStack(spacing: 2) {
            ForEach(RefreshIntervalOption.allCases) { option in
                let selected = model.generalPrefs.refreshInterval == option

                Button {
                    guard !selected else { return }
                    withAnimation(.easeInOut(duration: 0.16)) {
                        model.generalPrefs.refreshInterval = option
                        model.saveGeneralPrefs()
                    }
                } label: {
                    Text(option.label)
                        .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : OnboardingTheme.muted)
                        .padding(.horizontal, 8)
                        .frame(height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? OnboardingTheme.actionBlue : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh every \(option.label)")
                .accessibilityValue(selected ? "Selected" : "Not selected")
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(OnboardingTheme.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(OnboardingTheme.border, lineWidth: 0.8)
        )
    }

    private var lowPowerBanner: some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(OnboardingTheme.green.opacity(0.14))
                    .frame(width: 30, height: 30)
                Image(systemName: "leaf.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(OnboardingTheme.green)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Low Power Mode")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(OnboardingTheme.ink)
                Text("With throttling on, automatic checks wait at least 30 minutes between updates in Low Power Mode.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(OnboardingTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(OnboardingTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(OnboardingTheme.border, lineWidth: 1)
        )
    }
}

// MARK: - Step 5: Finish

private struct OnboardingFinishStep: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            OnboardingStepHeading(
                title: "Find reset credits and history",
                detail: "Open Overview to see quota and reset times for connected accounts."
            )

            VStack(spacing: 0) {
                OnboardingSettingRow(
                    icon: "ticket",
                    tint: OnboardingTheme.green,
                    title: "Reset credits in Providers",
                    detail: "Choose a Codex or Claude account. Codex balances can be missing or stale. Record Claude grants manually. Confirm availability and redeem at the provider."
                ) { EmptyView() }

                Divider().overlay(OnboardingTheme.border)

                OnboardingSettingRow(
                    icon: "chart.xyaxis.line",
                    tint: OnboardingTheme.blue,
                    title: "Reset history in Pacing",
                    detail: "Open Pacing from Overview and select your Codex or Claude account and quota window. History starts with eligible local readings and can have gaps."
                ) { EmptyView() }
            }
            .padding(.horizontal, 14)
            .background(OnboardingTheme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(OnboardingTheme.border, lineWidth: 1))

            widgetCallout
        }
    }

    private var widgetCallout: some View {
        HStack(alignment: .center, spacing: 12) {
            StudioIconTile(
                systemImage: "square.grid.2x2.fill",
                gradient: [OnboardingTheme.actionBlue, OnboardingTheme.actionTeal],
                size: 38,
                radius: 10
            )

            VStack(alignment: .leading, spacing: 2) {
                Text("Add a widget to Notification Center")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(OnboardingTheme.ink)
                Text("Open Notification Center, choose Edit Widgets, then search for AgentPace.")
                    .font(.system(size: 11))
                    .foregroundStyle(OnboardingTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Open Widgets") {
                model.completeOnboarding(destination: .widgets)
            }
            .buttonStyle(OnboardingSmallButtonStyle())
            .accessibilityIdentifier("onboarding-open-widgets")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(OnboardingTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(OnboardingTheme.border, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 6, y: 2)
    }
}

// MARK: - Menu Bar Style Helpers

private func onboardingMenuBarStyleTitle(_ style: MenuBarDisplayStyle) -> String {
    switch style.rawValue {
    case MenuBarDisplayStyle.stackedTwoLine.rawValue: return "Stacked"
    case MenuBarDisplayStyle.singleLine.rawValue: return "Compact"
    case MenuBarDisplayStyle.paceDots.rawValue: return "Pace Dots"
    case MenuBarDisplayStyle.iconOnly.rawValue: return "Icon"
    default: return "All accounts"
    }
}

private func onboardingMenuBarStyleDetail(_ style: MenuBarDisplayStyle) -> String {
    switch style.rawValue {
    case MenuBarDisplayStyle.stackedTwoLine.rawValue: return "Session + weekly, two lines"
    case MenuBarDisplayStyle.singleLine.rawValue: return "Both windows, one line"
    case MenuBarDisplayStyle.paceDots.rawValue: return "Icons + dots, per provider"
    case MenuBarDisplayStyle.iconOnly.rawValue: return "Glyph only, click for details"
    default: return "App icon, all accounts"
    }
}

private func onboardingMenuBarStyleSummary(_ style: MenuBarDisplayStyle) -> String {
    switch style.rawValue {
    case MenuBarDisplayStyle.stackedTwoLine.rawValue: return "Session and weekly quotas on two lines."
    case MenuBarDisplayStyle.singleLine.rawValue: return "Both windows on one line."
    case MenuBarDisplayStyle.paceDots.rawValue: return "Provider icons with compact pace dots."
    case MenuBarDisplayStyle.iconOnly.rawValue: return "AgentPace glyph only. Click for details."
    default: return "App icon that opens the all-accounts list."
    }
}

private func onboardingMenuBarStyleSymbol(_ style: MenuBarDisplayStyle) -> String {
    switch style.rawValue {
    case MenuBarDisplayStyle.stackedTwoLine.rawValue: return "rectangle.split.2x1"
    case MenuBarDisplayStyle.singleLine.rawValue: return "rectangle.compress.vertical"
    case MenuBarDisplayStyle.paceDots.rawValue: return "circle.grid.2x1.fill"
    case MenuBarDisplayStyle.iconOnly.rawValue: return "menubar.rectangle"
    default: return "square.stack.3d.up.fill"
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
