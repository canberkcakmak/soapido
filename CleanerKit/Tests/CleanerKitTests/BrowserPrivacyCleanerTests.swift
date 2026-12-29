import XCTest
@testable import CleanerKit

final class BrowserPrivacyCleanerTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var applications: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("BrowserPrivacyTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        applications = root.appendingPathComponent("Applications")
        for url in [home, applications] {
            try FileManager.default.createDirectory(at: url!, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        if let root, let walker = FileManager.default.enumerator(atPath: root.path) {
            for case let relative as String in walker {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: root.appendingPathComponent(relative).path
                )
            }
        }
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int = 4_096) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func makeApplication(named name: String) throws {
        try FileManager.default.createDirectory(
            at: applications.appendingPathComponent("\(name).app/Contents/MacOS"),
            withIntermediateDirectories: true
        )
    }

    private func makeChromeProfile(_ directory: String, name: String? = nil) throws {
        let profile = "Library/Application Support/Google/Chrome/\(directory)"
        for file in [
            "Preferences", "Secure Preferences", "Cookies", "History", "DIPS", "Login Data",
            "Web Data", "Bookmarks", "Favicons", "Sessions", "Extensions/abc/manifest.json",
            "Local Storage/leveldb/000001.log", "IndexedDB/https_example/LOG",
            "Service Worker/CacheStorage/index", "GPUCache/data_0",
        ] {
            try makeFile("\(profile)/\(file)")
        }
        try makeFile("Library/Caches/Google/Chrome/\(directory)/Cache/data_1")
        _ = name
    }

    private func makeChromeLocalState(names: [String: String]) throws {
        let cache = names.mapValues { ["name": $0] }
        let data = try JSONSerialization.data(withJSONObject: ["profile": ["info_cache": cache]])
        let url = home.appendingPathComponent(
            "Library/Application Support/Google/Chrome/Local State"
        )
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url)
    }

    private func makeCleaner(
        running: Set<String> = [],
        removal: RemovalPreference = .trash
    ) -> BrowserPrivacyCleaner {
        BrowserPrivacyCleaner(
            homeDirectory: home,
            applicationDirectories: [applications],
            removal: removal,
            isRunning: { path in running.contains(where: { path.hasSuffix($0) }) }
        )
    }

    private func items(_ cleaner: BrowserPrivacyCleaner) async -> [String: CleanupItem] {
        var byID: [String: CleanupItem] = [:]
        for item in await cleaner.scan().items { byID[item.id] = item }
        return byID
    }

    // MARK: - Which browsers exist

    func testOnlyTheBrowsersThatAreActuallyHereGetAHeading() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let cleaner = makeCleaner()
        XCTAssertEqual(cleaner.plannedGroupIDs, [BrowserGroup.chrome])

        let groups = Set(await cleaner.scan().items.compactMap(\.groupID))
        XCTAssertTrue(groups.contains(BrowserGroup.chrome))
        XCTAssertFalse(groups.contains(BrowserGroup.firefox))
        XCTAssertFalse(groups.contains(BrowserGroup.safari))
    }

    func testDataLeftBehindByAnUninstalledBrowserIsStillListed() async throws {
        try makeChromeProfile("Default")

        let found = await items(makeCleaner())

        XCTAssertNotNil(found["browser.chrome.uninstalled"])
        XCTAssertNotNil(found["browser.chrome.cookies"])
    }

    func testABrowserWithNeitherApplicationNorDataIsNotListed() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let groups = Set(await makeCleaner().scan().items.compactMap(\.groupID))

        XCTAssertFalse(groups.contains(BrowserGroup.edge))
        XCTAssertFalse(groups.contains(BrowserGroup.brave))
    }

    // MARK: - Danger map 31: the browser is open

    func testNothingCanBeRemovedWhileTheBrowserIsRunning() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let found = await items(makeCleaner(running: ["Google Chrome.app"]))
        let cookies = try XCTUnwrap(found["browser.chrome.cookies"])

        XCTAssertEqual(cookies.unmetPreconditions.count, 1)
        XCTAssertFalse(RemovalPlanner.willExecute(cookies))
        if case .blocked = RemovalPlanner.action(for: cookies) {} else {
            XCTFail("a row of a running browser has to be blocked")
        }
        XCTAssertNotNil(found["browser.chrome.running"])
    }

    func testTheRowsRunWhenTheBrowserIsClosedAndStillCarryTheGuard() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let found = await items(makeCleaner())
        let cookies = try XCTUnwrap(found["browser.chrome.cookies"])

        XCTAssertTrue(RemovalPlanner.willExecute(cookies))
        XCTAssertEqual(cookies.unmetPreconditions, [])
        XCTAssertEqual(cookies.preconditions.count, 1)
        guard case .applicationNotRunning(let bundlePath) = cookies.preconditions[0].check else {
            return XCTFail("the guard has to be re-checkable, not a scan-time note")
        }
        XCTAssertTrue(bundlePath.hasSuffix("Google Chrome.app"))
        XCTAssertNil(found["browser.chrome.running"])
    }

    // MARK: - Tiers

    func testEachKindOfDataSitsAtTheTierItsLossDeserves() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let found = await items(makeCleaner())

        XCTAssertEqual(found["browser.chrome.httpCache"]?.risk, .on)
        XCTAssertEqual(found["browser.chrome.serviceWorkers"]?.risk, .on)
        XCTAssertEqual(found["browser.chrome.icons"]?.risk, .on)
        XCTAssertEqual(found["browser.chrome.cookies"]?.risk, .off)
        XCTAssertEqual(found["browser.chrome.history"]?.risk, .off)
        XCTAssertEqual(found["browser.chrome.bounceTracking"]?.risk, .off)
        XCTAssertEqual(found["browser.chrome.siteStorage"]?.risk, .off)
        XCTAssertEqual(found["browser.chrome.sessions"]?.risk, .off)
        XCTAssertEqual(found["browser.chrome.passwords"]?.risk, .locked)
        XCTAssertEqual(found["browser.chrome.autofill"]?.risk, .locked)
        XCTAssertEqual(found["browser.chrome.bookmarks"]?.risk, .locked)
        XCTAssertEqual(found["browser.chrome.settings"]?.risk, .locked)
        XCTAssertEqual(found["browser.chrome.extensions"]?.risk, .locked)
    }

    func testEveryRowBelowTheOpenTierCarriesItsSentence() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        for item in await makeCleaner().scan().items where item.risk.requiresWarning {
            XCTAssertNotNil(item.displayedWarning, item.id)
        }
    }

    func testTheFileThatNamesTheProfilesIsLockedWithTheSettings() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        try makeChromeLocalState(names: ["Default": "Work"])

        let found = await items(makeCleaner())
        let settings = try XCTUnwrap(found["browser.chrome.settings"])

        XCTAssertEqual(settings.risk, .locked)
        XCTAssertTrue(settings.effectiveRemovalPaths.contains { $0.lastPathComponent == "Local State" })
    }

    func testTheWalletRowBelongsToTheBrowserThatHasAWallet() async throws {
        try makeApplication(named: "Brave Browser")
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        let brave = "Library/Application Support/BraveSoftware/Brave-Browser/Default"
        try makeFile("\(brave)/Preferences")
        try makeFile("\(brave)/BraveWallet/wallet.dat")

        let found = await items(makeCleaner())

        XCTAssertEqual(found["browser.brave.wallet"]?.risk, .locked)
        XCTAssertNil(found["browser.chrome.wallet"])
    }

    func testTheOnDeviceModelIsItsOwnRowRatherThanPartOfTheCache() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        try makeFile("Library/Application Support/Google/Chrome/OptGuideOnDeviceModel/weights.bin")

        let found = await items(makeCleaner())
        let model = try XCTUnwrap(found["browser.chrome.onDeviceModel"])
        let cache = try XCTUnwrap(found["browser.chrome.httpCache"])

        XCTAssertEqual(model.risk, .off)
        XCTAssertFalse(
            cache.effectiveRemovalPaths.contains { $0.path.contains("OptGuideOnDeviceModel") }
        )
    }

    // MARK: - Databases travel as a group

    func testADatabaseIsRemovedWithItsJournalAndWriteAheadLog() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        let profile = "Library/Application Support/Google/Chrome/Default"
        try makeFile("\(profile)/History-journal")
        try makeFile("\(profile)/History-wal")
        try makeFile("\(profile)/History-shm")

        let found = await items(makeCleaner())
        let history = try XCTUnwrap(found["browser.chrome.history"])
        let names = Set(history.effectiveRemovalPaths.map(\.lastPathComponent))

        XCTAssertTrue(names.isSuperset(of: ["History", "History-journal", "History-wal", "History-shm"]))
    }

    // MARK: - Profiles

    func testRowsCoverEveryProfileAndTheListSaysHowManyThereAre() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        try makeChromeProfile("Profile 1")
        try makeChromeLocalState(names: ["Default": "Work", "Profile 1": "Private"])

        let found = await items(makeCleaner())
        let cookies = try XCTUnwrap(found["browser.chrome.cookies"])
        let profiles = try XCTUnwrap(found["browser.chrome.profiles"])

        XCTAssertEqual(
            Set(cookies.effectiveRemovalPaths.map { $0.deletingLastPathComponent().lastPathComponent }),
            ["Default", "Profile 1"]
        )
        XCTAssertEqual(profiles.risk, .info)
        XCTAssertEqual(profiles.displayedWarning?.contains("Private"), true)
    }

    func testAProfileMissingFromTheBrowsersOwnRecordIsStillFound() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        try makeChromeProfile("Profile 7")
        try makeChromeLocalState(names: ["Default": "Work"])

        let found = await items(makeCleaner())
        let cookies = try XCTUnwrap(found["browser.chrome.cookies"])

        XCTAssertEqual(
            Set(cookies.effectiveRemovalPaths.map { $0.deletingLastPathComponent().lastPathComponent }),
            ["Default", "Profile 7"]
        )
    }

    // MARK: - Safari

    private func makeSafari() throws {
        try makeApplication(named: "Safari")
        try makeFile("Library/Safari/History.db")
        try makeFile("Library/Safari/Bookmarks.plist")
        try makeFile("Library/Safari/RecentlyClosedTabs.plist")
        try makeFile(
            "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies"
        )
        try makeFile(
            "Library/Containers/com.apple.Safari/Data/Library/WebKit/WebsiteData/ResourceLoadStatistics/observations.db"
        )
    }

    func testSafarisHistoryIsLockedWhileChromiumsIsMerelyUnticked() async throws {
        try makeSafari()
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let found = await items(makeCleaner())

        XCTAssertEqual(found["browser.safari.history"]?.risk, .locked)
        XCTAssertEqual(found["browser.chrome.history"]?.risk, .off)
    }

    func testTheTrackerLearningIsOfferedUntickedRatherThanSilentlyCleared() async throws {
        try makeSafari()

        let found = await items(makeCleaner())
        let statistics = try XCTUnwrap(found["browser.safari.trackingProtection"])

        XCTAssertEqual(statistics.risk, .off)
        XCTAssertNotNil(statistics.displayedWarning)
    }

    func testSafarisPasswordsAreNamedAndNeverOffered() async throws {
        try makeSafari()

        let found = await items(makeCleaner())
        let row = try XCTUnwrap(found["browser.safari.passwords-elsewhere"])

        XCTAssertEqual(row.risk, .info)
        XCTAssertNil(found["browser.safari.passwords"])
    }

    func testARefusedSafariFolderCostsARowRatherThanTheWholeModule() async throws {
        try makeSafari()
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0],
            ofItemAtPath: home.appendingPathComponent("Library/Safari").path
        )

        let result = await makeCleaner().scan()
        let found = Dictionary(uniqueKeysWithValues: result.items.map { ($0.id, $0) })

        XCTAssertNotNil(found["browser.safari.permission"])
        XCTAssertNil(found["browser.safari.history"])
        XCTAssertNotNil(found["browser.chrome.cookies"])
        XCTAssertEqual(result.unreadablePaths.count, 1)
    }

    // MARK: - Firefox

    func testFirefoxHistoryIsLockedBecauseTheBookmarksAreInTheSameFile() async throws {
        try makeApplication(named: "Firefox")
        let profile = "Library/Application Support/Firefox/Profiles/abc.default-release"
        try makeFile("\(profile)/prefs.js")
        try makeFile("\(profile)/places.sqlite")
        try makeFile("\(profile)/cookies.sqlite")

        let found = await items(makeCleaner())

        XCTAssertEqual(found["browser.firefox.history"]?.risk, .locked)
        XCTAssertEqual(found["browser.firefox.cookies"]?.risk, .off)
        XCTAssertNil(found["browser.firefox.bookmarks"])
    }

    // MARK: - The list itself

    func testEveryHeadingThisModuleCanProduceHasATitle() {
        for id in [
            BrowserGroup.safari, BrowserGroup.chrome, BrowserGroup.brave, BrowserGroup.edge,
            BrowserGroup.firefox, BrowserGroup.notes,
        ] {
            XCTAssertNotEqual(CleanupGroups.title(for: id), id, id)
            XCTAssertNotEqual(CleanupGroups.sortIndex(of: id), CleanupGroups.sortIndex(of: "?"), id)
        }
    }

    func testABrowserWithNothingToCleanSaysSoInsteadOfShowingNothing() async throws {
        try makeApplication(named: "Google Chrome")
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Application Support/Google/Chrome"),
            withIntermediateDirectories: true
        )

        let found = await items(makeCleaner())

        XCTAssertNotNil(found["browser.chrome.empty"])
    }

    func testTheRemovalPreferenceDecidesTheMethodAndWhatTheRowMayPromise() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let byTrash = await items(makeCleaner())
        let trashed = try XCTUnwrap(byTrash["browser.chrome.cookies"])
        XCTAssertEqual(trashed.method, .trash)
        XCTAssertEqual(trashed.reversibility, .trash)

        let byDeletion = await items(makeCleaner(removal: .permanent))
        let deleted = try XCTUnwrap(byDeletion["browser.chrome.cookies"])
        XCTAssertEqual(deleted.method, .permanent)
        XCTAssertEqual(deleted.reversibility, .none)
    }

    func testTheScanSaysWhatItDeliberatelyLeftOut() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")

        let found = await items(makeCleaner())

        XCTAssertEqual(found["browser.note.other-applications"]?.groupID, BrowserGroup.notes)
    }

    func testACountableFileNamesItsCountAndAnUnreadableOneDoesNot() async throws {
        try makeApplication(named: "Google Chrome")
        try makeChromeProfile("Default")
        let logins = home.appendingPathComponent(
            "Library/Application Support/Google/Chrome/Default/Login Data"
        )
        try SQLiteFixture.write(table: "logins", rows: 160, to: logins)

        let withCount = await items(makeCleaner())
        let counted = try XCTUnwrap(withCount["browser.chrome.passwords"])
        XCTAssertNotEqual(counted.title, BrowserDataKind.passwords.title)

        try Data(repeating: 9, count: 32).write(to: logins)
        let withoutCount = await items(makeCleaner())
        let uncounted = try XCTUnwrap(withoutCount["browser.chrome.passwords"])
        XCTAssertEqual(uncounted.title, BrowserDataKind.passwords.title)
    }
}
