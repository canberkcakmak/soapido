import CleanerKit
import UserNotifications
import XCTest
@testable import SoapidoApp

extension OnboardingReaders {
    static func standIn(
        fullDiskAccess: FullDiskAccessStatus = .notGranted,
        finderAnswer: PermissionStatus = .notAsked
    ) -> OnboardingReaders {
        OnboardingReaders(
            fullDiskAccess: { fullDiskAccess },
            finder: { .notAsked },
            askFinder: { finderAnswer },
            notifications: { .notDetermined }
        )
    }
}

@MainActor
final class OnboardingFlowTests: XCTestCase {
    private let store = InMemoryDefaults.Store()
    private lazy var defaults = InMemoryDefaults(store: store)
    private lazy var preferences = Preferences(defaults: defaults)

    private func flow(
        fullDiskAccess: FullDiskAccessStatus = .notGranted,
        finderAnswer: PermissionStatus = .notAsked
    ) -> OnboardingFlow {
        OnboardingFlow(
            preferences: preferences,
            defaults: defaults,
            readers: .standIn(fullDiskAccess: fullDiskAccess, finderAnswer: finderAnswer)
        )
    }

    func testAFreshInstallStartsAtTheWelcome() {
        let onboarding = flow()

        XCTAssertTrue(onboarding.isActive)
        XCTAssertEqual(onboarding.page, .welcome)
    }

    func testThePageSurvivesARelaunch() {
        flow().open(.finder)

        XCTAssertEqual(flow().page, .step(.finder))
    }

    func testTheStepsSkipWhatIsAlreadyGranted() async {
        let onboarding = flow(fullDiskAccess: .granted)
        await onboarding.refresh()

        onboarding.startSteps()

        XCTAssertEqual(onboarding.page, .step(.personalFolders))
    }

    func testSayingNoToThePersonalFoldersSettlesThemAndMovesOn() async {
        let onboarding = flow()
        onboarding.open(.personalFolders)

        await onboarding.answerPersonalFolders(false)

        XCTAssertFalse(preferences.isPersonalFoldersQuestionOpen)
        XCTAssertFalse(preferences.scansProtectedFolders)
        XCTAssertEqual(onboarding.status(of: .personalFolders), .denied)
        XCTAssertEqual(onboarding.page, .step(.finder))
    }

    func testAFinderGrantMovesOnByItself() async {
        let onboarding = flow(finderAnswer: .granted)
        onboarding.open(.finder)

        await onboarding.askFinder()

        XCTAssertEqual(onboarding.status(of: .finder), .granted)
        XCTAssertEqual(onboarding.page, .step(.notifications))
    }

    func testAFullDiskAccessGrantStaysOnItsPage() async {
        let onboarding = flow(fullDiskAccess: .granted)
        onboarding.open(.fullDiskAccess)

        await onboarding.watchFullDiskAccess()

        XCTAssertEqual(onboarding.status(of: .fullDiskAccess), .granted)
        XCTAssertEqual(onboarding.page, .step(.fullDiskAccess))
        XCTAssertEqual(flow().page, .step(.fullDiskAccess))
    }

    func testARefusedFinderStaysOnItsPage() async {
        let onboarding = flow(finderAnswer: .denied)
        onboarding.open(.finder)

        await onboarding.askFinder()

        XCTAssertEqual(onboarding.status(of: .finder), .denied)
        XCTAssertEqual(onboarding.page, .step(.finder))
    }

    func testFinishingClosesItForGood() {
        let onboarding = flow()
        onboarding.open(.notifications)

        onboarding.finish()

        XCTAssertFalse(onboarding.isActive)
        XCTAssertFalse(FirstRunGate(defaults: defaults).shouldShow)
        XCTAssertNil(defaults.string(forKey: OnboardingFlow.pageKey))
        XCTAssertFalse(flow().isActive)
    }

    func testBackFromTheFirstStepIsTheOverview() {
        let onboarding = flow()
        onboarding.open(.fullDiskAccess)

        onboarding.goBack()

        XCTAssertEqual(onboarding.page, .overview)
    }

    func testNotificationsCountOnlyWithTheWatchOn() {
        XCTAssertEqual(OnboardingFlow.watchStatus(authorization: .authorized, isWatching: false), .notAsked)
        XCTAssertEqual(OnboardingFlow.watchStatus(authorization: .authorized, isWatching: true), .granted)
        XCTAssertEqual(OnboardingFlow.watchStatus(authorization: .denied, isWatching: true), .denied)
        XCTAssertEqual(OnboardingFlow.watchStatus(authorization: .notDetermined, isWatching: true), .notAsked)
    }
}

final class OnboardingPageTests: XCTestCase {
    func testTheNextPageSkipsSettledPermissions() {
        XCTAssertEqual(
            OnboardingPage.following(nil, settled: [.fullDiskAccess, .personalFolders]),
            .step(.finder)
        )
        XCTAssertEqual(OnboardingPage.following(.finder, settled: [.notifications]), .done)
        XCTAssertEqual(OnboardingPage.following(nil, settled: Set(OnboardingPermission.allCases)), .done)
    }

    func testEveryPageRoundTripsThroughItsStoredValue() {
        let pages: [OnboardingPage] = [.welcome, .overview, .done]
            + OnboardingPermission.allCases.map(OnboardingPage.step)
        for page in pages {
            XCTAssertEqual(OnboardingPage(storedValue: page.storedValue), page)
        }
        XCTAssertNil(OnboardingPage(storedValue: "step.unknown"))
        XCTAssertNil(OnboardingPage(storedValue: ""))
    }
}
