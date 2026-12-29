import XCTest
@testable import CleanerKit

final class FormatSignatureTests: XCTestCase {
    func testSequentialSpecifiersMatchTheirArguments() {
        XCTAssertTrue(FormatSignature("%@ — %d items").accepts(["a", 3]))
        XCTAssertFalse(FormatSignature("%@ — %d items").accepts([3, "a"]))
    }

    func testACountMismatchIsRefused() {
        XCTAssertFalse(FormatSignature("%@ — %@ — %d").accepts(["a", 3]))
        XCTAssertFalse(FormatSignature("%@").accepts(["a", 3]))
    }

    func testTheCrashingPairIsRefused() {
        let table = "%1$@ — %2$@ untouched, %3$d items"
        XCTAssertFalse(FormatSignature(table).accepts(["tmp", 12]))
        XCTAssertTrue(FormatSignature(table).accepts(["tmp", "7 days", 12]))
    }

    func testEscapedPercentIsNotASpecifier() {
        XCTAssertTrue(FormatSignature("Swap is %d%% full").accepts([97]))
        XCTAssertTrue(FormatSignature("%%100").accepts([]))
    }

    func testWidthAndLengthModifiersAreSkipped() {
        XCTAssertTrue(FormatSignature("%.2f / %ld").accepts([1.5, 2]))
        XCTAssertTrue(FormatSignature("%-8@|").accepts(["x"]))
    }

    func testMixedPositionalAndSequentialIsRefused() {
        XCTAssertFalse(FormatSignature("%1$@ %d").accepts(["a", 1]))
    }

    func testAGapInPositionsIsRefused() {
        XCTAssertFalse(FormatSignature("%1$@ %3$d").accepts(["a", 1]))
    }

    func testUnsupportedConversionsAreRefused() {
        XCTAssertFalse(FormatSignature("%s").accepts(["a"]))
        XCTAssertFalse(FormatSignature("%p").accepts([1]))
    }

    func testATruncatedPositionalSpecifierIsRefusedRatherThanTrapping() {
        XCTAssertFalse(FormatSignature("%1$").accepts(["a"]))
        XCTAssertFalse(FormatSignature("removed %1$").accepts(["a"]))
        XCTAssertFalse(FormatSignature("%1$@ — %2$").accepts(["a", "b"]))
    }

    func testAPositionMarkerAsAValueTypeIsRefusedRatherThanTrapping() {
        XCTAssertEqual(FormatSignature("%1$").conversions, [.init(position: nil, kind: .unsupported)])
    }

    func testOneArgumentReadAsTwoTypesIsRefused() {
        XCTAssertFalse(FormatSignature("%1$@ %1$d").accepts([1]))
        XCTAssertFalse(FormatSignature("%1$@ %1$d").accepts(["a"]))
        XCTAssertTrue(FormatSignature("%1$@ %1$@").accepts(["a"]))
    }

    func testAPositionLargerThanAnIntegerIsRefused() {
        XCTAssertFalse(FormatSignature("%99999999999999999999$@").accepts(["a"]))
    }

    func testNoMalformedShapeTrapsAndNothingAcceptedCrashesTheFormatter() throws {
        let lists: [[CVarArg]] = [["a"], [1], [1.5], ["a", 1], [1, "a"], ["a", "b", 3]]

        for format in try Self.malformedShapes() {
            let signature = FormatSignature(format)
            for arguments in lists where signature.accepts(arguments) {
                _ = String(format: format, locale: .current, arguments: arguments)
            }
        }
    }

    private static func malformedShapes() throws -> [String] {
        let alphabet = Array("%1$@d#. -sl0")
        var shapes: [String] = []
        for first in alphabet {
            shapes.append(String(first))
            for second in alphabet {
                shapes.append(String([first, second]))
                for third in alphabet {
                    shapes.append(String([first, second, third]))
                }
            }
        }

        let adversarial = [
            "%1$@ — %2$@ untouched, %3$d items",
            "%#@count@ %1$@",
            "%1$#@count@",
            "%99999999999999999999$@",
            "%0$@ %0$d",
            "%1$@ %1$d",
            "Swap is %d%% full",
            "%2$@ %1$",
            "%-8.3lld",
            "%#@",
            "%@%",
        ]
        for format in adversarial + (try tableValues()) {
            for length in 0...format.count {
                shapes.append(String(format.prefix(length)))
            }
        }
        return shapes
    }

    private static func tableValues() throws -> [String] {
        var values: [String] = []
        for localization in localizationBundle.localizations {
            guard let url = localizationBundle.url(
                forResource: "Localizable",
                withExtension: "strings",
                subdirectory: nil,
                localization: localization
            ), let table = NSDictionary(contentsOf: url) as? [String: String] else { continue }
            values.append(contentsOf: table.values.filter { $0.contains("%") })
        }
        return values
    }

    func testFormattingABrokenKeyFallsBackInsteadOfCrashing() {
        let rendered = format(key: "cache.temp.stale.title", arguments: ["tmp", 12])
        XCTAssertFalse(rendered.isEmpty)
    }
}
