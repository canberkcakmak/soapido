import Foundation
import XCTest
@testable import CleanerKit

final class LocalizationTests: XCTestCase {
    private static var reference: String {
        localizationBundle.developmentLocalization ?? "tr"
    }

    private static var translations: [String] {
        localizationBundle.localizations.filter { $0 != reference }.sorted()
    }

    private func table(_ localization: String) throws -> [String: String] {
        let url = try XCTUnwrap(
            localizationBundle.url(
                forResource: "Localizable",
                withExtension: "strings",
                subdirectory: nil,
                localization: localization
            ),
            "\(localization) table not found"
        )
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
    }

    private func keys(_ localization: String) throws -> Set<String> {
        let url = try XCTUnwrap(
            localizationBundle.url(
                forResource: "Localizable",
                withExtension: "stringsdict",
                subdirectory: nil,
                localization: localization
            ),
            "\(localization) plural table not found"
        )
        let plurals = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
        return Set(try table(localization).keys).union(plurals.keys)
    }

    func testEveryLanguageDeclaresTheSameKeys() throws {
        let reference = try keys(Self.reference)

        for localization in Self.translations {
            let translated = try keys(localization)
            XCTAssertEqual(reference.subtracting(translated).sorted(), [], localization)
            XCTAssertEqual(translated.subtracting(reference).sorted(), [], localization)
        }
    }

    func testFormatSpecifiersMatchPositionByPosition() throws {
        let reference = try table(Self.reference)

        for localization in Self.translations {
            let translated = try table(localization)
            for (key, format) in reference {
                let candidate = try XCTUnwrap(translated[key], "\(localization): \(key)")
                XCTAssertEqual(
                    Self.specifiers(in: format),
                    Self.specifiers(in: candidate),
                    "format specifiers differ: \(localization)/\(key)"
                )
            }
        }
    }

    func testEveryKeyTheSourcesAskForExistsInEveryTable() throws {
        let used = try Self.keysUsedInSources()
        XCTAssertFalse(used.isEmpty, "no L(\"…\") call found in the sources")

        for localization in localizationBundle.localizations.sorted() {
            XCTAssertEqual(used.subtracting(try keys(localization)).sorted(), [], localization)
        }
    }

    func testEveryLanguageAnswersWithASentenceRatherThanTheKey() throws {
        for localization in localizationBundle.localizations.sorted() {
            let bundle = try XCTUnwrap(
                localizationBundle.url(forResource: localization, withExtension: "lproj")
                    .flatMap { Bundle(path: $0.path) },
                localization
            )
            let key = "cache.module.title"
            XCTAssertNotEqual(
                bundle.localizedString(forKey: key, value: key, table: nil),
                key,
                localization
            )
        }
    }

    func testTheScanSeesAKeyWrittenBelowTheOpeningParenthesis() {
        let source = """
        Text(L("plain.key"))
        Text(L(
            "wrapped.key",
            duration
        ))
        let file = URL("not.a.key")
        let combined = LL("also.not.a.key")
        """

        XCTAssertEqual(LocalizationTests.keys(in: source), ["plain.key", "wrapped.key"])
    }

    func testEveryLocalisationCallNamesItsKeyInPlace() throws {
        var offenders: [String] = []
        for (path, source) in try Self.sourceFiles() {
            let code = source.replacingOccurrences(of: "//.*", with: "", options: .regularExpression)
            guard code.range(
                of: "(?<!func )(?<![A-Za-z0-9_])L\\((?!\\s*[\")])",
                options: .regularExpression
            ) != nil else { continue }
            offenders.append(path)
        }

        XCTAssertEqual(offenders.sorted(), [])
    }

    func testEveryKeyInTheTablesHasAReaderInTheSources() throws {
        let sources = try Self.sourceText()

        let orphans = try keys(Self.reference).filter { !sources.contains("\"\($0)\"") }.sorted()
        XCTAssertEqual(orphans, [])
    }

    func testNoTranslatedStringIsFrozenIntoAStatic() throws {
        XCTAssertEqual(try Self.staticsBuiltFromTheTables(), [])
    }

    func testTableActuallyLoadsRatherThanFallingBackToTheKey() {
        XCTAssertNotEqual(L("cache.module.title"), "cache.module.title")
    }

    func testDurationTextRendersTheNumber() {
        let week = DurationText.days(7 * 24 * 60 * 60)
        let hour = DurationText.hours(60 * 60)

        XCTAssertTrue(week.contains("7"), week)
        XCTAssertTrue(hour.contains("1"), hour)
    }

    private static func keysUsedInSources() throws -> Set<String> {
        var keys: Set<String> = []
        for (_, source) in try sourceFiles() {
            keys.formUnion(Self.keys(in: source))
        }
        return keys
    }

    static func keys(in source: String) -> Set<String> {
        guard let expression = try? NSRegularExpression(
            pattern: "(?<![A-Za-z0-9_])L\\(\\s*\"([^\"]+)\""
        ) else { return [] }

        let range = NSRange(source.startIndex..., in: source)
        var keys: Set<String> = []
        for match in expression.matches(in: source, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: source) else { continue }
            keys.insert(String(source[keyRange]))
        }
        return keys
    }

    private static func staticsBuiltFromTheTables() throws -> [String] {
        var offenders: [String] = []
        for (path, source) in try sourceFiles() {
            let characters = Array(source)
            var index = 0
            while let declaration = Self.nextStatic(in: characters, from: &index) {
                guard let initialiser = Self.initialiser(in: characters, from: index) else { continue }
                if initialiser.range(of: "(?<![A-Za-z0-9_])L\\(", options: .regularExpression) != nil {
                    offenders.append("\(path):\(declaration)")
                }
            }
        }
        return offenders.sorted()
    }

    private static func nextStatic(in characters: [Character], from index: inout Int) -> String? {
        let needle = Array("static let ")
        while index + needle.count < characters.count {
            if Array(characters[index..<(index + needle.count)]) == needle {
                index += needle.count
                var name = ""
                while index < characters.count,
                      characters[index].isLetter || characters[index].isNumber
                        || characters[index] == "_" || characters[index] == "`" {
                    name.append(characters[index])
                    index += 1
                }
                return name
            }
            index += 1
        }
        index = characters.count
        return nil
    }

    private static func initialiser(in characters: [Character], from index: Int) -> String? {
        var cursor = index
        var depth = 0
        var assignment: Int?
        while cursor < characters.count {
            let character = characters[cursor]
            if character == "\n", depth == 0 { break }
            if "([{".contains(character) { depth += 1 }
            if ")]}".contains(character) { depth -= 1 }
            if character == "=", depth == 0, characters[cursor + 1] != "=" {
                assignment = cursor
                break
            }
            cursor += 1
        }
        guard let assignment else { return nil }

        cursor = assignment + 1
        let start = cursor
        depth = 0
        while cursor < characters.count {
            let character = characters[cursor]
            if "([{".contains(character) { depth += 1 }
            if ")]}".contains(character) { depth -= 1 }
            if character == "\n", depth <= 0 { break }
            cursor += 1
        }
        return String(characters[start..<cursor])
    }

    private static func sourceText() throws -> String {
        try sourceFiles().map(\.source).joined(separator: "\n")
    }

    private static func sourceFiles() throws -> [(path: String, source: String)] {
        try PackageSources.files()
    }

    private static func specifiers(in format: String) -> [Int: String] {
        let pattern = "%(?:(\\d+)\\$)?[-+ #0]*\\d*(?:\\.\\d+)?(?:hh|h|ll|l|q|z|t|j|L)?([@%a-zA-Z])"
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [:] }
        let range = NSRange(format.startIndex..., in: format)

        var specifiers: [Int: String] = [:]
        var nextPosition = 1
        for match in expression.matches(in: format, range: range) {
            guard let conversionRange = Range(match.range(at: 2), in: format) else { continue }
            let conversion = String(format[conversionRange])
            if conversion == "%" { continue }

            let position: Int
            if let explicitRange = Range(match.range(at: 1), in: format),
               let explicit = Int(format[explicitRange]) {
                position = explicit
            } else {
                position = nextPosition
                nextPosition += 1
            }
            specifiers[position] = conversion
        }
        return specifiers
    }
}
