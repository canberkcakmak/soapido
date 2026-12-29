import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class BrowserModuleTests: XCTestCase {
    func testTheSidebarAndTheCleanerNameTheSameModule() {
        XCTAssertEqual(ScanModule.browserPrivacy.rawValue, BrowserPrivacyCleaner().id)
        XCTAssertEqual(ScanModule(rawValue: "browser-privacy"), .browserPrivacy)
    }

    func testTheModuleIsBuiltAndCarriesTheRemovalPreference() throws {
        let preferences = Preferences(defaults: InMemoryDefaults())
        preferences.removalMethod = .permanent

        let cleaner = try XCTUnwrap(
            CleanerModules.production(for: preferences)
                .compactMap { $0 as? BrowserPrivacyCleaner }
                .first
        )

        XCTAssertEqual(cleaner.removal, .permanent)
        XCTAssertEqual(cleaner.dimension, .disk)
    }

    func testEveryBrowserHeadingHasItsOwnSymbol() {
        for id in [
            BrowserGroup.safari, BrowserGroup.chrome, BrowserGroup.brave, BrowserGroup.edge,
            BrowserGroup.firefox,
        ] {
            XCTAssertNotEqual(GroupSymbol.name(for: id), "folder", id)
        }
        XCTAssertEqual(GroupSymbol.name(for: BrowserGroup.notes), "info.circle")
    }
}
