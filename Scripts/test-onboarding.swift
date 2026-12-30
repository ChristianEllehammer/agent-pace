import Foundation

/// Compile with AGENTPACE_STUDIO_TESTS and use a unique test executable name to isolate defaults.
@main
@MainActor
enum OnboardingTests {
    static func main() {
        let process = ProcessInfo.processInfo
        precondition(Bundle.main.bundleIdentifier == nil)
        precondition(process.processName.hasPrefix("agentpace-onboarding-tests-"))
        precondition(process.environment["CFFIXED_USER_HOME"] == NSHomeDirectory(), "Use an isolated test home")

        let defaults = UserDefaults.standard
        let keys = [OnboardingProgress.defaultsKey, OnboardingPreferences.defaultsKey]
        precondition(keys.allSatisfy { defaults.object(forKey: $0) == nil }, "Use a fresh test domain")
        defer { keys.forEach { defaults.removeObject(forKey: $0) } }

        let model = makeModel()
        let menuBar = model.menuBarPrefs
        let refresh = model.generalPrefs
        let launchAtLogin = model.launchAtLogin
        let backgroundSync = model.launchAgentInstalled

        model.prepareOnboardingIfNeeded()
        check(model, .inProgress, .welcome, presented: true)
        model.goBackOnboarding()
        check(model, .inProgress, .welcome, presented: true)

        model.advanceOnboarding()
        check(model, .inProgress, .providers, presented: true)
        checkResumeInstructions(model, sidebarHidden: false)
        model.leaveOnboarding(for: .provider(.codex), step: .providers)
        check(model, .inProgress, .providers, presented: false)
        precondition(model.selection == .provider(.codex) && model.showsOnboardingResume)

        let reopened = makeModel()
        reopened.onboarding = .loadFromDefaults()
        reopened.prepareOnboardingIfNeeded()
        check(reopened, .inProgress, .providers, presented: true)

        model.presentOnboarding()
        check(model, .inProgress, .providers, presented: true)
        model.advanceOnboarding()
        check(model, .inProgress, .menuBar, presented: true)
        model.skipOnboarding()
        check(model, .skipped, .menuBar, presented: false)
        precondition(model.showsOnboardingResume)

        reopened.isOnboardingPresented = false
        reopened.onboarding = .loadFromDefaults()
        reopened.prepareOnboardingIfNeeded()
        check(reopened, .skipped, .menuBar, presented: false)

        model.hideOnboardingResumeCard()
        precondition(!model.showsOnboardingResume)
        precondition(OnboardingPreferences.loadFromDefaults().hidesSidebarResumeCard)
        check(model, .skipped, .menuBar, presented: false)
        model.presentOnboarding()
        check(model, .inProgress, .menuBar, presented: true)

        model.goBackOnboarding()
        checkResumeInstructions(model, sidebarHidden: true)
        model.leaveOnboarding(for: .provider(.codex), step: .providers)
        check(model, .inProgress, .providers, presented: false)
        precondition(model.selection == .provider(.codex) && !model.showsOnboardingResume)
        model.presentOnboarding() // The Settings > General > Setup guide action calls this method.
        check(model, .inProgress, .providers, presented: true)
        checkResumeInstructions(model, sidebarHidden: true)
        precondition(OnboardingPreferences.loadFromDefaults().hidesSidebarResumeCard)
        model.advanceOnboarding()
        check(model, .inProgress, .menuBar, presented: true)

        model.advanceOnboarding()
        check(model, .inProgress, .background, presented: true)
        model.advanceOnboarding()
        check(model, .inProgress, .finish, presented: true)
        model.goBackOnboarding()
        check(model, .inProgress, .background, presented: true)
        model.advanceOnboarding()
        model.advanceOnboarding()
        check(model, .completed, .finish, presented: false)
        precondition(model.selection == .overview && !model.showsOnboardingResume)
        model.prepareOnboardingIfNeeded()
        check(model, .completed, .finish, presented: false)

        model.presentOnboarding()
        check(model, .inProgress, .welcome, presented: true)
        model.goToOnboardingStep(.finish)
        model.completeOnboarding(destination: .widgets)
        check(model, .completed, .finish, presented: false)
        precondition(model.selection == .widgets)
        precondition(model.menuBarPrefs == menuBar && model.generalPrefs == refresh)
        precondition(model.launchAtLogin == launchAtLogin && model.launchAgentInstalled == backgroundSync)

        print("Onboarding passed: first launch, step navigation, provider handoff, restart, skip, hidden reminder, visible and hidden resume guidance, Overview, replay, and Widgets")
    }

    private static func checkResumeInstructions(_ model: StudioViewModel, sidebarHidden: Bool) {
        let settingsPath = "Settings › General › Setup guide"
        let general = model.onboardingResumeInstructions
        let provider = model.onboardingProviderResumeInstructions
        precondition(general.contains(settingsPath))
        precondition(provider.contains("Resume Guide in \(settingsPath)"))
        precondition(general.contains("sidebar") == !sidebarHidden)
        precondition(provider.contains("sidebar") == !sidebarHidden)
        precondition(provider.contains("Continue setup guide") == !sidebarHidden)
    }

    private static func makeModel() -> StudioViewModel {
        StudioViewModel(loadStoredState: false, startBackgroundServices: false)
    }

    private static func check(
        _ model: StudioViewModel,
        _ status: OnboardingStatus,
        _ step: OnboardingStep,
        presented: Bool
    ) {
        let progress = OnboardingProgress(status: status, step: step)
        precondition(model.onboarding == progress && model.isOnboardingPresented == presented)
        precondition(OnboardingProgress.loadFromDefaults() == progress)
    }
}
