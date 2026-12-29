import CleanerKit
import Foundation
import Sparkle

@MainActor
@Observable
final class AppUpdater {
    static let launchesWaitedKey = "updates.launchesWaitedForOnboarding"

    /// False while Sparkle is already downloading in the background.
    private(set) var canCheckForUpdates = false
    private(set) var automaticallyChecksForUpdates = false
    private(set) var automaticallyDownloadsUpdates = false
    private(set) var allowsAutomaticUpdates = false
    private(set) var waitingVersion: String?

    @ObservationIgnored private let controls: any UpdaterControls
    @ObservationIgnored private var observation: AnyObject?
    @ObservationIgnored private var hasStarted = false
    /// Retained here because Sparkle holds its delegate weakly.
    @ObservationIgnored private var standard: (controller: SPUStandardUpdaterController, reminders: GentleUpdateReminders)?

    convenience init() {
        let reminders = GentleUpdateReminders()
        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: reminders
        )
        self.init(controls: controller.updater)
        standard = (controller, reminders)
        reminders.updater = self
    }

    init(controls: any UpdaterControls) {
        self.controls = controls
        mirror()
        observation = controls.observeChanges { [weak self] in self?.mirror() }
    }

    func startAtLaunch(after onboarding: OnboardingFlow, defaults: UserDefaults = .standard) {
        let waited = defaults.integer(forKey: Self.launchesWaitedKey)
        let waits = onboarding.isActive && (waited == 0 || (waited == 1 && onboarding.resumesSavedPage))
        guard waits else {
            start()
            return
        }
        defaults.set(waited + 1, forKey: Self.launchesWaitedKey)
        onboarding.onFinish = { [weak self] in self?.start() }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        do {
            try controls.start()
        } catch {
            CleanerLog.app.error("updater not started: \(error.localizedDescription, privacy: .public)")
        }
        mirror()
    }

    var feedHost: String? {
        controls.feedURL?.host()
    }

    /// Automatic installs ride on automatic checks, and only while Sparkle allows them.
    var canChangeAutomaticInstall: Bool {
        automaticallyChecksForUpdates && allowsAutomaticUpdates
    }

    func checkForUpdates() {
        start()
        controls.checkForUpdates()
    }

    func updateWillShow(version: String, userInitiated: Bool) {
        guard !userInitiated else { return }
        waitingVersion = version
    }

    func waitingUpdateSeen() {
        waitingVersion = nil
    }

    /// Called only from a switch: Sparkle stores the value as the user's own choice.
    func setAutomaticallyChecksForUpdates(_ isOn: Bool) {
        controls.automaticallyChecksForUpdates = isOn
    }

    func setAutomaticallyDownloadsUpdates(_ isOn: Bool) {
        controls.automaticallyDownloadsUpdates = isOn
    }

    private func mirror() {
        canCheckForUpdates = !hasStarted || controls.canCheckForUpdates
        automaticallyChecksForUpdates = controls.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = controls.automaticallyDownloadsUpdates
        allowsAutomaticUpdates = controls.allowsAutomaticUpdates
    }
}
