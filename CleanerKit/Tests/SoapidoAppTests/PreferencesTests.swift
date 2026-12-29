import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class PreferencesTests: XCTestCase {
    func testFreshInstallMatchesTheShippedConstants() {
        let preferences = Preferences(defaults: InMemoryDefaults())

        XCTAssertEqual(preferences.language, .system)
        XCTAssertTrue(preferences.scansOnLaunch)
        XCTAssertEqual(preferences.removalMethod, .trash)
        XCTAssertEqual(preferences.temporaryThresholds, TemporaryThresholds.default)
        XCTAssertEqual(preferences.disabledModules, [])
        XCTAssertTrue(ScanModule.allCases.allSatisfy(preferences.isEnabled))
        XCTAssertFalse(preferences.scansProtectedFolders)
        XCTAssertEqual(preferences.userJunkSections, .default)
        XCTAssertFalse(preferences.userJunkSections.contains(.staleDownloads))
    }

    func testPersonalFoldersReachTheScanOnlyOnceTheSwitchIsOn() {
        let preferences = Preferences(defaults: InMemoryDefaults())

        preferences.answerPersonalFolders(true)

        XCTAssertEqual(preferences.userJunkSections, .all)
        XCTAssertTrue(preferences.userJunkSections.contains(.staleDownloads))
    }

    func testTheQuestionIsOpenUntilItIsAnsweredEitherWay() {
        for answer in [true, false] {
            let preferences = Preferences(defaults: InMemoryDefaults())
            XCTAssertTrue(preferences.isPersonalFoldersQuestionOpen, "\(answer)")

            preferences.answerPersonalFolders(answer)

            XCTAssertFalse(preferences.isPersonalFoldersQuestionOpen, "\(answer)")
            XCTAssertEqual(preferences.scansProtectedFolders, answer)
        }
    }

    func testAnAnsweredQuestionIsStillAnsweredInTheNextInstance() {
        for answer in [true, false] {
            let store = InMemoryDefaults.Store()
            Preferences(defaults: InMemoryDefaults(store: store)).answerPersonalFolders(answer)

            let second = Preferences(defaults: InMemoryDefaults(store: store))

            XCTAssertFalse(second.isPersonalFoldersQuestionOpen, "\(answer)")
            XCTAssertEqual(second.scansProtectedFolders, answer)
        }
    }

    func testChoosingALanguageWritesItIntoAppleLanguages() {
        let defaults = InMemoryDefaults()
        let preferences = Preferences(defaults: defaults)

        preferences.language = .turkish
        XCTAssertEqual(appleLanguages(in: defaults), ["tr"])

        preferences.language = .english
        XCTAssertEqual(appleLanguages(in: defaults), ["en"])
    }

    func testChoosingARightToLeftLanguageLaysTheWindowOutRightToLeft() {
        let defaults = InMemoryDefaults()
        let preferences = Preferences(defaults: defaults)

        preferences.language = .arabic

        XCTAssertEqual(defaults.object(forKey: "AppleTextDirection") as? Bool, true)
        XCTAssertEqual(
            defaults.object(forKey: "NSForceRightToLeftWritingDirection") as? Bool,
            true
        )
    }

    func testChoosingALeftToRightLanguageLeavesTheWindowAlone() {
        let defaults = InMemoryDefaults()
        let preferences = Preferences(defaults: defaults)
        preferences.language = .arabic

        for language in [LanguagePreference.english, .turkish, .japanese, .system] {
            preferences.language = language
            XCTAssertNil(defaults.object(forKey: "AppleTextDirection"), "\(language)")
            XCTAssertNil(
                defaults.object(forKey: "NSForceRightToLeftWritingDirection"),
                "\(language)"
            )
            preferences.language = .arabic
        }
    }

    func testChoosingTheSystemLanguageRemovesTheOverride() {
        let defaults = InMemoryDefaults()
        let preferences = Preferences(defaults: defaults)
        preferences.language = .english
        XCTAssertNotNil(defaults.object(forKey: "AppleLanguages"))

        preferences.language = .system

        XCTAssertNil(defaults.object(forKey: "AppleLanguages"))
    }

    func testALaunchScanTurnedOffAsTextStaysOff() {
        let store = InMemoryDefaults.Store()
        let defaults = InMemoryDefaults(store: store)
        defaults.set("NO", forKey: "preferences.scansOnLaunch")
        XCTAssertFalse(Preferences(defaults: defaults).scansOnLaunch)

        defaults.set("YES", forKey: "preferences.scansOnLaunch")
        XCTAssertTrue(Preferences(defaults: defaults).scansOnLaunch)
    }

    func testValuesSurviveIntoASecondInstance() {
        let store = InMemoryDefaults.Store()
        let first = Preferences(defaults: InMemoryDefaults(store: store))
        first.scansOnLaunch = false
        first.removalMethod = .permanent
        first.staleTemporaryDays = 30
        first.activeTemporaryHours = 6
        first.setEnabled(false, for: .memory)
        first.answerPersonalFolders(true)

        let second = Preferences(defaults: InMemoryDefaults(store: store))

        XCTAssertFalse(second.scansOnLaunch)
        XCTAssertEqual(second.removalMethod, .permanent)
        XCTAssertEqual(second.staleTemporaryDays, 30)
        XCTAssertEqual(second.activeTemporaryHours, 6)
        XCTAssertEqual(second.disabledModules, [.memory])
        XCTAssertTrue(second.scansProtectedFolders)
        XCTAssertEqual(
            second.temporaryThresholds,
            TemporaryThresholds(staleAge: 30 * 24 * 60 * 60, activeAge: 6 * 60 * 60)
        )
    }

    func testRelaunchIsOnlyRequiredWhileTheChoiceDiffersFromTheRunningLanguage() {
        let preferences = Preferences(defaults: InMemoryDefaults())
        XCTAssertFalse(preferences.requiresRelaunch)

        preferences.language = .english
        XCTAssertTrue(preferences.requiresRelaunch)

        preferences.language = .system
        XCTAssertFalse(preferences.requiresRelaunch)
    }

    func testAStoredThresholdOutsideTheOfferedOptionsFallsBackToTheDefault() {
        let defaults = InMemoryDefaults()
        defaults.set(999, forKey: "preferences.scan.staleTemporaryDays")
        defaults.set("always", forKey: "preferences.scan.activeTemporaryHours")

        let preferences = Preferences(defaults: defaults)

        XCTAssertEqual(preferences.staleTemporaryDays, Preferences.defaultStaleTemporaryDays)
        XCTAssertEqual(preferences.activeTemporaryHours, Preferences.defaultActiveTemporaryHours)
    }

    func testNoOfferedActiveWindowIsShorterThanTheShippedOne() {
        XCTAssertEqual(Preferences.activeTemporaryHourOptions.min(), Preferences.defaultActiveTemporaryHours)
    }

    private func appleLanguages(in defaults: UserDefaults) -> [String]? {
        defaults.object(forKey: "AppleLanguages") as? [String]
    }
}
