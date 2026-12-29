import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class CleanerModulesTests: XCTestCase {
    private func makePreferences() -> Preferences {
        Preferences(defaults: InMemoryDefaults())
    }

    func testEveryModuleRunsUntilOneIsTurnedOff() {
        let preferences = makePreferences()
        XCTAssertEqual(
            CleanerModules.production(for: preferences).map(\.id).sorted(),
            ScanModule.allCases.map(\.rawValue).sorted()
        )

        preferences.setEnabled(false, for: .memory)

        XCTAssertEqual(
            CleanerModules.production(for: preferences).map(\.id),
            ScanModule.allCases.filter { $0 != .memory }.map(\.rawValue)
        )
    }

    func testTheCacheCleanerCarriesTheConfiguredThresholdsAndRemovalMethod() throws {
        let preferences = makePreferences()
        preferences.staleTemporaryDays = 1
        preferences.activeTemporaryHours = 12
        preferences.removalMethod = .permanent

        let cleaner = try XCTUnwrap(
            CleanerModules.production(for: preferences).compactMap { $0 as? CacheCleaner }.first
        )

        XCTAssertEqual(
            cleaner.thresholds,
            TemporaryThresholds(staleAge: 24 * 60 * 60, activeAge: 12 * 60 * 60)
        )
        XCTAssertEqual(cleaner.removal, .permanent)
    }

    func testThePersonalFolderSwitchReachesBothModulesThatCanTouchOne() throws {
        let preferences = makePreferences()

        let closed = CleanerModules.production(for: preferences)
        XCTAssertEqual(
            try XCTUnwrap(closed.compactMap { $0 as? UserJunkCleaner }.first).sections,
            .default
        )
        XCTAssertFalse(
            try XCTUnwrap(closed.compactMap { $0 as? CacheCleaner }.first).scansProtectedFolders
        )

        preferences.answerPersonalFolders(true)

        let open = CleanerModules.production(for: preferences)
        XCTAssertEqual(
            try XCTUnwrap(open.compactMap { $0 as? UserJunkCleaner }.first).sections,
            .all
        )
        XCTAssertTrue(
            try XCTUnwrap(open.compactMap { $0 as? CacheCleaner }.first).scansProtectedFolders
        )
    }

    func testThePersonalFolderSwitchAlsoReachesTheLargeFileModule() throws {
        let preferences = makePreferences()
        preferences.removalMethod = .permanent

        let closed = try XCTUnwrap(
            CleanerModules.production(for: preferences)
                .compactMap { $0 as? LargeAndDuplicateCleaner }.first
        )
        XCTAssertFalse(closed.scansPersonalFolders)
        XCTAssertEqual(closed.removal, .permanent)

        preferences.answerPersonalFolders(true)

        XCTAssertTrue(
            try XCTUnwrap(
                CleanerModules.production(for: preferences)
                    .compactMap { $0 as? LargeAndDuplicateCleaner }.first
            ).scansPersonalFolders
        )
    }

    func testTheStoreAsksItsFactoryOnEveryScan() async {
        let ids = ["first", "second"]
        var call = 0
        let store = CleanerStore(makeCleaners: {
            defer { call += 1 }
            return [StubCleaner(id: ids[min(call, ids.count - 1)])]
        })

        await store.refresh()
        XCTAssertEqual(store.modules.map(\.id), ["first"])

        await store.refresh()
        XCTAssertEqual(store.modules.map(\.id), ["second"])
    }
}

private struct StubCleaner: Cleaner {
    let id: String
    var title: String { id }
    let dimension = ResourceDimension.disk

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        ScanResult(items: [])
    }
}
