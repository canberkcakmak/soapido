import Foundation
import XCTest
@testable import CleanerKit

final class PluralTests: XCTestCase {
    private static var localizations: [String] { localizationBundle.localizations.sorted() }

    private static var reference: String { localizationBundle.developmentLocalization ?? "tr" }

    private func lproj(_ localization: String) throws -> Bundle {
        let url = try XCTUnwrap(
            localizationBundle.url(forResource: localization, withExtension: "lproj"),
            "\(localization).lproj not found"
        )
        return try XCTUnwrap(Bundle(path: url.path))
    }

    private func pluralEntries(_ localization: String) throws -> [String: [String: Any]] {
        let url = try XCTUnwrap(
            localizationBundle.url(
                forResource: "Localizable",
                withExtension: "stringsdict",
                subdirectory: nil,
                localization: localization
            ),
            "\(localization) plural table is not bundled"
        )
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: [String: Any]])
    }

    func testEveryPluralTableShipsInTheBuiltBundle() throws {
        for localization in Self.localizations {
            XCTAssertFalse(try pluralEntries(localization).isEmpty, localization)
        }
    }

    func testAPluralKeyIsAnsweredInThePreferredLanguage() throws {
        let localization = try XCTUnwrap(
            Bundle.preferredLocalizations(from: localizationBundle.localizations).first
        )
        let bundle = try lproj(localization)

        for count in [0, 1, 2, 5, 21] {
            let format = bundle.localizedString(forKey: "ui.item_count", value: "", table: nil)
            let expected = String(format: format, locale: .current, arguments: [count])

            XCTAssertEqual(L("ui.item_count", count), expected)
            XCTAssertFalse(expected.contains("%"), expected)
        }
    }

    func testEnglishWordsOneDifferentlyFromMany() throws {
        let bundle = try lproj("en")
        let locale = Locale(identifier: "en_US")

        for (key, entry) in try pluralEntries("en") {
            let signature = try XCTUnwrap(PluralTable.expanded(entry).map(FormatSignature.init))
            let format = bundle.localizedString(forKey: key, value: "", table: nil)

            let one = String(format: format, locale: locale, arguments: Self.arguments(signature, count: 1))
            let many = String(format: format, locale: locale, arguments: Self.arguments(signature, count: 5))

            XCTAssertNotEqual(one.replacingOccurrences(of: "1", with: "5"), many, key)
        }
    }

    func testEveryPluralVariableDeclaresTheOtherCategory() throws {
        for localization in Self.localizations {
            for (key, entry) in try pluralEntries(localization) {
                for (name, value) in entry where name != "NSStringLocalizedFormatKey" {
                    let variable = try XCTUnwrap(value as? [String: Any], "\(localization)/\(key)")
                    XCTAssertNotNil(variable["other"], "\(localization)/\(key)/\(name)")
                }
            }
        }
    }

    func testEveryEntryAnswersEveryCountWithWords() throws {
        for localization in Self.localizations {
            let bundle = try lproj(localization)
            let locale = Locale(identifier: localization)

            for (key, entry) in try pluralEntries(localization) {
                let signature = try XCTUnwrap(PluralTable.expanded(entry).map(FormatSignature.init))
                let format = bundle.localizedString(forKey: key, value: "", table: nil)

                for count in [0, 1, 2, 3, 5, 11, 21, 100, 101, 1_000, 1_000_000] {
                    let rendered = String(
                        format: format,
                        locale: locale,
                        arguments: Self.arguments(signature, count: count)
                    )

                    XCTAssertFalse(rendered.isEmpty, "\(localization)/\(key)")
                    XCTAssertFalse(rendered.contains("%"), "\(localization)/\(key): \(rendered)")
                    XCTAssertFalse(rendered.contains("(null)"), "\(localization)/\(key): \(rendered)")
                }
            }
        }
    }

    func testEveryLanguageDeclaresThePluralOfTheSameKeys() throws {
        let reference = Set(try pluralEntries(Self.reference).keys)

        for localization in Self.localizations {
            let translated = Set(try pluralEntries(localization).keys)
            XCTAssertEqual(reference.subtracting(translated).sorted(), [], localization)
            XCTAssertEqual(translated.subtracting(reference).sorted(), [], localization)
        }
    }

    func testNoKeyIsWrittenInBothTheFlatTableAndThePluralTable() throws {
        for localization in Self.localizations {
            let url = try XCTUnwrap(
                localizationBundle.url(
                    forResource: "Localizable",
                    withExtension: "strings",
                    subdirectory: nil,
                    localization: localization
                )
            )
            let flat = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
            let plural = try pluralEntries(localization)

            XCTAssertEqual(Set(flat.keys).intersection(plural.keys).sorted(), [], localization)
        }
    }

    func testAPluralFormatIsCheckedAgainstWhatTheEntryDeclares() throws {
        XCTAssertFalse(FormatSignature("%#@count@").accepts([1]))
        XCTAssertFalse(FormatSignature("%#@count@").accepts(["1"]))

        let table = PluralTable(bundle: try lproj("en"))
        XCTAssertTrue(try XCTUnwrap(table.signature(for: "ui.item_count")).accepts([1]))
        XCTAssertFalse(try XCTUnwrap(table.signature(for: "ui.item_count")).accepts(["1"]))
        XCTAssertTrue(try XCTUnwrap(table.signature(for: "ui.items_and_bytes")).accepts(["12 MB", 3]))
        XCTAssertNil(table.signature(for: "ui.overview"))
    }

    func testAnEntryWhoseCategoryReadsAnotherTypeIsRefused() {
        let sound: [String: Any] = [
            "NSStringLocalizedFormatKey": "%#@count@",
            "count": [
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                "NSStringFormatValueTypeKey": "d",
                "other": "%d items"
            ]
        ]
        let mismatched: [String: Any] = [
            "NSStringLocalizedFormatKey": "%#@count@",
            "count": [
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                "NSStringFormatValueTypeKey": "d",
                "other": "%@ items"
            ]
        ]

        XCTAssertEqual(PluralTable.expanded(sound), "%d")
        XCTAssertNil(PluralTable.expanded(mismatched))
    }

    func testAMalformedPluralEntryIsRefusedRatherThanTrapping() {
        let truncatedValueType: [String: Any] = [
            "NSStringLocalizedFormatKey": "%#@count@",
            "count": [
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                "NSStringFormatValueTypeKey": "1$",
                "other": "%d items"
            ]
        ]
        let zeroPosition: [String: Any] = [
            "NSStringLocalizedFormatKey": "%#@count@",
            "count": [
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                "NSStringFormatValueTypeKey": "d",
                "other": "%0$d items"
            ]
        ]

        XCTAssertNil(PluralTable.expanded(truncatedValueType))
        XCTAssertNil(PluralTable.expanded(zeroPosition))
    }

    func testEveryLanguageReadsTheSameArgumentsInTheSameOrder() throws {
        let reference = try pluralEntries(Self.reference)

        for localization in Self.localizations {
            let entries = try pluralEntries(localization)
            for (key, entry) in reference {
                let translated = try XCTUnwrap(entries[key], "\(localization)/\(key)")
                let referenceFormat = try XCTUnwrap(PluralTable.expanded(entry), key)
                let translatedFormat = try XCTUnwrap(
                    PluralTable.expanded(translated),
                    "\(localization)/\(key)"
                )

                XCTAssertEqual(
                    FormatSignature(referenceFormat).kinds,
                    FormatSignature(translatedFormat).kinds,
                    "\(localization)/\(key)"
                )
            }
        }
    }

    private static func arguments(_ signature: FormatSignature, count: Int) -> [CVarArg] {
        (signature.kinds ?? []).map { kind in
            switch kind {
            case .integer: return count as CVarArg
            case .floatingPoint: return Double(count) as CVarArg
            case .object, .unsupported: return "x" as CVarArg
            }
        }
    }
}
