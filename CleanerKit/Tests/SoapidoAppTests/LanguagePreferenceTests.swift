import Foundation
import XCTest
@testable import CleanerKit
@testable import SoapidoApp

final class LanguagePreferenceTests: XCTestCase {
    private var shipped: Set<String> {
        Set(localizationBundle.localizations.map { $0.lowercased() })
    }

    func testEveryOfferedLanguageHasATableInTheBundle() throws {
        for language in LanguagePreference.translations {
            let identifier = try XCTUnwrap(language.localeIdentifier, language.rawValue)
            XCTAssertTrue(shipped.contains(identifier.lowercased()), identifier)
        }
    }

    func testEveryShippedTableIsOfferedByThePicker() {
        let offered = Set(LanguagePreference.translations.compactMap { $0.localeIdentifier?.lowercased() })

        for localization in shipped {
            XCTAssertTrue(offered.contains(localization), localization)
        }
    }

    func testTheSystemOptionLeadsAndTheLanguagesFollowTheirOwnNames() {
        XCTAssertEqual(LanguagePreference.allCases.first, .system)
        XCTAssertEqual(
            LanguagePreference.translations.count,
            LanguagePreference.allCases.count - 1
        )

        let names = LanguagePreference.translations.map(\.label)
        XCTAssertEqual(names, names.sorted())
    }

    func testEveryLanguageCarriesItsOwnIdentifier() {
        let identifiers = LanguagePreference.translations.compactMap(\.localeIdentifier)

        XCTAssertNil(LanguagePreference.system.localeIdentifier)
        XCTAssertEqual(identifiers.count, LanguagePreference.translations.count)
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
    }

    func testEveryOptionIsNamedRatherThanKeyed() {
        for language in LanguagePreference.allCases {
            XCTAssertFalse(language.label.hasPrefix("settings.language."), language.rawValue)
            XCTAssertFalse(language.label.isEmpty, language.rawValue)
        }
    }
}
