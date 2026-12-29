import Sparkle
import XCTest
@testable import SoapidoApp

@MainActor
final class AppUpdaterTests: XCTestCase {
    func testStartingWritesNothingToSparkle() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)
        updater.start()

        XCTAssertTrue(updater.automaticallyChecksForUpdates)
        XCTAssertFalse(updater.automaticallyDownloadsUpdates)
        XCTAssertEqual(sparkle.writes, [])
    }

    func testTurningAutomaticChecksOffReachesSparkleAndEverySwitch() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)
        updater.setAutomaticallyDownloadsUpdates(true)

        updater.setAutomaticallyChecksForUpdates(false)

        XCTAssertFalse(sparkle.automaticallyChecksForUpdates)
        XCTAssertFalse(updater.automaticallyChecksForUpdates)
        XCTAssertFalse(updater.canChangeAutomaticInstall)
        XCTAssertFalse(updater.automaticallyDownloadsUpdates)
        XCTAssertEqual(sparkle.writes, ["installs true", "checks false"])
    }

    func testAutomaticInstallsStartOffAndCanBeTurnedOn() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)

        XCTAssertTrue(updater.canChangeAutomaticInstall)
        XCTAssertFalse(updater.automaticallyDownloadsUpdates)

        updater.setAutomaticallyDownloadsUpdates(true)

        XCTAssertTrue(sparkle.automaticallyDownloadsUpdates)
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
    }

    func testAutomaticInstallsStayOffWhileChecksAreOff() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)
        updater.setAutomaticallyChecksForUpdates(false)

        updater.setAutomaticallyDownloadsUpdates(true)

        XCTAssertFalse(updater.automaticallyDownloadsUpdates)
        XCTAssertEqual(sparkle.writes, ["checks false"])
    }

    func testTurningChecksBackOnRestoresTheInstallChoice() {
        let updater = AppUpdater(controls: SparkleStandIn())
        updater.setAutomaticallyDownloadsUpdates(true)
        updater.setAutomaticallyChecksForUpdates(false)

        updater.setAutomaticallyChecksForUpdates(true)

        XCTAssertTrue(updater.canChangeAutomaticInstall)
        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
    }

    func testTheInstallSwitchFollowsSparklesOwnWindow() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)

        sparkle.tickAutomaticInstallInUpdateWindow()

        XCTAssertTrue(updater.automaticallyDownloadsUpdates)
    }

    func testTheCheckButtonsFollowWhetherSparkleCanCheck() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)
        updater.start()

        sparkle.canCheckForUpdates = false

        XCTAssertFalse(updater.canCheckForUpdates)
    }

    func testACheckGoesThroughSparkle() {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)
        updater.start()

        updater.checkForUpdates()

        XCTAssertEqual(sparkle.checkRequests, 1)
        XCTAssertEqual(sparkle.starts, 1)
    }

    func testTheCaptionNamesTheFeedsHost() {
        XCTAssertEqual(AppUpdater(controls: SparkleStandIn()).feedHost, "soapido.com")
    }
}

@MainActor
final class UpdaterStartTests: XCTestCase {
    private let store = InMemoryDefaults.Store()
    private lazy var defaults = InMemoryDefaults(store: store)

    private struct Launch {
        let sparkle: SparkleStandIn
        let updater: AppUpdater
        let onboarding: OnboardingFlow
    }

    private func launch() -> Launch {
        let sparkle = SparkleStandIn()
        let updater = AppUpdater(controls: sparkle)
        let onboarding = OnboardingFlow(
            preferences: Preferences(defaults: defaults),
            defaults: defaults,
            readers: .standIn()
        )
        updater.startAtLaunch(after: onboarding, defaults: defaults)
        return Launch(sparkle: sparkle, updater: updater, onboarding: onboarding)
    }

    private func reachTheLastPage(of onboarding: OnboardingFlow) {
        onboarding.open(.notifications)
        onboarding.advance()
        XCTAssertEqual(onboarding.page, .done)
    }

    func testTheFirstLaunchWithTheOnboardingLeavesSparkleWaiting() {
        let first = launch()

        XCTAssertTrue(first.onboarding.isActive)
        XCTAssertEqual(first.sparkle.starts, 0)
        XCTAssertEqual(first.sparkle.checkRequests, 0)
    }

    func testFinishingTheOnboardingStartsSparkle() {
        let first = launch()
        reachTheLastPage(of: first.onboarding)

        first.onboarding.finish()

        XCTAssertEqual(first.sparkle.starts, 1)
    }

    func testSettingTheOnboardingAsideStartsSparkle() {
        let first = launch()
        first.onboarding.begin()

        first.onboarding.finish()

        XCTAssertEqual(first.sparkle.starts, 1)
        XCTAssertTrue(first.updater.automaticallyChecksForUpdates)
    }

    func testTheSwitchTurnedOffOnTheLastPageIsInPlaceBeforeSparkleStarts() {
        let first = launch()
        reachTheLastPage(of: first.onboarding)
        first.updater.setAutomaticallyChecksForUpdates(false)
        XCTAssertEqual(first.sparkle.starts, 0)

        first.onboarding.finish()

        XCTAssertEqual(first.sparkle.starts, 1)
        XCTAssertFalse(first.sparkle.automaticallyChecksForUpdates)
        XCTAssertEqual(first.sparkle.writes, ["checks false"])
    }

    func testTheNextLaunchStartsSparkleWithTheOnboardingStillUnfinished() {
        _ = launch()

        let next = launch()

        XCTAssertTrue(next.onboarding.isActive)
        XCTAssertFalse(next.onboarding.resumesSavedPage)
        XCTAssertEqual(next.sparkle.starts, 1)
    }

    func testTheRelaunchThatResumesTheFullDiskAccessPageStillWaits() {
        let first = launch()
        first.onboarding.begin()
        first.onboarding.open(.fullDiskAccess)

        let relaunch = launch()

        XCTAssertEqual(relaunch.onboarding.page, .step(.fullDiskAccess))
        XCTAssertEqual(relaunch.sparkle.starts, 0)

        reachTheLastPage(of: relaunch.onboarding)
        relaunch.onboarding.finish()

        XCTAssertEqual(relaunch.sparkle.starts, 1)
    }

    func testTheLaunchAfterAResumedOneStartsSparkle() {
        let first = launch()
        first.onboarding.open(.fullDiskAccess)
        _ = launch()

        let third = launch()

        XCTAssertTrue(third.onboarding.isActive)
        XCTAssertTrue(third.onboarding.resumesSavedPage)
        XCTAssertEqual(third.sparkle.starts, 1)
    }

    func testALaunchWithoutTheOnboardingStartsSparkleAtOnce() {
        FirstRunGate(defaults: defaults).acknowledge()

        let launched = launch()

        XCTAssertFalse(launched.onboarding.isActive)
        XCTAssertEqual(launched.sparkle.starts, 1)
    }

    func testACheckThePersonAsksForWorksWhileSparkleWaits() {
        let first = launch()
        XCTAssertTrue(first.updater.canCheckForUpdates)

        first.updater.checkForUpdates()

        XCTAssertEqual(first.sparkle.starts, 1)
        XCTAssertEqual(first.sparkle.checkRequests, 1)

        first.onboarding.finish()

        XCTAssertEqual(first.sparkle.starts, 1)
    }
}

@MainActor
final class GentleUpdateReminderTests: XCTestCase {
    func testAScheduledUpdateWaitsUntilItIsSeen() {
        let updater = AppUpdater(controls: SparkleStandIn())

        updater.updateWillShow(version: "1.2.0", userInitiated: false)
        XCTAssertEqual(updater.waitingVersion, "1.2.0")

        updater.waitingUpdateSeen()
        XCTAssertNil(updater.waitingVersion)
    }

    func testAnUpdateThePersonAskedForLeavesNoReminder() {
        let updater = AppUpdater(controls: SparkleStandIn())

        updater.updateWillShow(version: "1.2.0", userInitiated: true)

        XCTAssertNil(updater.waitingVersion)
    }

    func testTurningToTheUpdateWindowClearsTheReminder() {
        let updater = AppUpdater(controls: SparkleStandIn())
        let reminders = GentleUpdateReminders()
        reminders.updater = updater
        updater.updateWillShow(version: "1.2.0", userInitiated: false)

        reminders.standardUserDriverDidReceiveUserAttention(forUpdate: .empty())

        XCTAssertNil(updater.waitingVersion)
    }

    func testTheEndOfTheUpdateSessionClearsTheReminder() {
        let updater = AppUpdater(controls: SparkleStandIn())
        let reminders = GentleUpdateReminders()
        reminders.updater = updater
        updater.updateWillShow(version: "1.2.0", userInitiated: false)

        reminders.standardUserDriverWillFinishUpdateSession()

        XCTAssertNil(updater.waitingVersion)
    }

    func testSparkleFindsEveryReminderCallback() {
        let reminders = GentleUpdateReminders()

        XCTAssertTrue(reminders.supportsGentleScheduledUpdateReminders)
        for selector in [
            "supportsGentleScheduledUpdateReminders",
            "standardUserDriverWillHandleShowingUpdate:forUpdate:state:",
            "standardUserDriverDidReceiveUserAttentionForUpdate:",
            "standardUserDriverWillFinishUpdateSession",
        ] {
            XCTAssertTrue(reminders.responds(to: NSSelectorFromString(selector)), selector)
        }
    }
}
