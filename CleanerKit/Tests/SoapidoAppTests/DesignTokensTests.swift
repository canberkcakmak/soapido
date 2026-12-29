import XCTest
@testable import SoapidoApp

final class DesignTokensTests: XCTestCase {
    func testEveryRoundedRectangleIsASquircle() {
        XCTAssertEqual(Brand.card.style, .continuous)
        XCTAssertEqual(Brand.compactCard.style, .continuous)
        XCTAssertEqual(Brand.control.style, .continuous)
    }

    func testTheThreeRadiiAreDistinctSteps() {
        XCTAssertGreaterThan(Brand.cornerRadius, Brand.compactCornerRadius)
        XCTAssertGreaterThan(Brand.compactCornerRadius, Brand.controlCornerRadius)
    }

    func testNoScreenWritesItsOwnCornerRadius() throws {
        for needle in ["RoundedRectangle(cornerRadius:", ".cornerRadius("] {
            XCTAssertEqual(try Self.sourcesMatching(needle), [], needle)
        }
    }

    func testNoScreenDialsItsOwnAccentWash() throws {
        let offenders = try Self.sourcesMatching("Brand.accent.opacity(")
        XCTAssertEqual(offenders, [])
    }

    func testNoScreenBuildsItsOwnMotion() throws {
        let needles = [
            "Animation.", ".timingCurve(", ".easeIn", ".easeOut", ".linear",
            ".smooth", ".spring", ".bouncy", ".snappy",
            ".interpolatingSpring", ".interactiveSpring",
            ".repeatForever", ".repeatCount(", ".delay(", ".speed(",
        ]
        for needle in needles {
            XCTAssertEqual(try Self.sourcesMatching(needle), [], needle)
        }
    }

    func testNoScreenMixesItsOwnColour() throws {
        let hues = [
            "red", "orange", "yellow", "green", "mint", "teal", "cyan", "blue",
            "indigo", "purple", "pink", "brown", "gray", "grey", "black", "white",
        ]
        XCTAssertEqual(
            try Self.sources(matching: "\\.(?:\(hues.joined(separator: "|")))\\b"),
            []
        )
        for needle in ["Color(", "NSColor(", "#colorLiteral"] {
            XCTAssertEqual(try Self.sourcesMatching(needle), [], needle)
        }
    }

    func testNoScreenDialsItsOwnOpacity() throws {
        let offenders = try Self.sources { source in
            Self.numbers(passedTo: ".opacity(", in: source).contains { $0 != 0 && $0 != 1 }
        }
        XCTAssertEqual(offenders, [])
    }

    func testTheMotionGuardCatchesTheSpellingsItUsedToMiss() {
        let needles = [
            "Animation.", ".timingCurve(", ".easeIn", ".easeOut", ".linear",
            ".smooth", ".spring", ".bouncy", ".snappy",
            ".interpolatingSpring", ".interactiveSpring",
            ".repeatForever", ".repeatCount(", ".delay(", ".speed(",
        ]
        let written = [
            "withAnimation(.easeInOut(duration: 0.2)) { isOpen = true }",
            "withAnimation(.spring) { isOpen = true }",
            "withAnimation(.bouncy) { isOpen = true }",
            "withAnimation(.snappy(duration: 0.3)) { isOpen = true }",
            "let motion = Animation.easeOut(duration: 0.4)",
            ".animation(.linear(duration: 0.2), value: isOpen)",
            ".animation(Brand.settle.repeatForever(), value: isOpen)",
        ]
        for line in written {
            XCTAssertTrue(needles.contains { line.contains($0) }, line)
        }
        XCTAssertFalse(
            needles.contains { "withAnimation(Brand.snap) { isOpen = true }".contains($0) }
        )
    }

    func testTheOpacityGuardLetsVisibilityThroughAndStopsAWash() {
        XCTAssertEqual(Self.numbers(passedTo: ".opacity(", in: "Divider().opacity(0.5)"), [0.5])
        XCTAssertEqual(
            Self.numbers(passedTo: ".opacity(", in: ".opacity(isOpen ? 1 : 0)"),
            [1, 0]
        )
        XCTAssertEqual(
            Self.numbers(passedTo: ".opacity(", in: ".opacity(Brand.quietRuleOpacity)"),
            []
        )
    }

    func testALandingLeavesTheOrbitAtTheOrbitSpeed() {
        for turns in [0.02, 0.25, 0.5, 0.99] {
            XCTAssertEqual(
                2 * turns / Brand.landingDuration(turns: turns),
                1 / Brand.orbitDuration,
                accuracy: 1e-9,
                "\(turns) turns"
            )
        }
    }

    func testALandingNeverRunsFasterThanTheLapItCameOutOf() {
        for turns in [0.02, 0.25, 0.5, 0.99] {
            XCTAssertLessThanOrEqual(
                turns / Brand.landingDuration(turns: turns),
                1 / Brand.orbitDuration,
                "\(turns) turns"
            )
        }
    }

    func testTheArcIsLaidOutOnTheCurveTheCapsuleLandsOn() {
        XCTAssertEqual(Brand.landingProgress(0), 0, accuracy: 1e-9)
        XCTAssertEqual(Brand.landingProgress(1), 1, accuracy: 1e-9)
        XCTAssertEqual(Brand.landingProgress(0.5), 0.75, accuracy: 1e-9)

        for turns in [0.02, 0.25, 0.5, 0.99] {
            let duration = Brand.landingDuration(turns: turns)
            let step = 1e-6
            let speed = Brand.landingProgress(step) * turns / (step * duration)
            XCTAssertEqual(speed, 1 / Brand.orbitDuration, accuracy: 1e-4, "\(turns) turns")
        }
    }

    func testTheArcStopsWhenItHasArrived() {
        XCTAssertEqual(Brand.landingProgress(4), 1, accuracy: 1e-9)
        XCTAssertEqual(Brand.landingProgress(-2), 0, accuracy: 1e-9)
    }

    private static let tokenFile = "DesignTokens.swift"

    private static func sourcesMatching(_ needle: String) throws -> [String] {
        try sources { $0.contains(needle) }
    }

    private static func sources(matching pattern: String) throws -> [String] {
        let expression = try NSRegularExpression(pattern: pattern)
        return try sources { source in
            expression.firstMatch(
                in: source,
                range: NSRange(source.startIndex..., in: source)
            ) != nil
        }
    }

    private static func sources(where offends: (String) -> Bool) throws -> [String] {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/SoapidoApp")
        guard let files = FileManager.default.enumerator(atPath: sources.path) else {
            throw XCTSkip("no source tree at \(sources.path)")
        }

        var offenders: [String] = []
        for case let path as String in files
        where path.hasSuffix(".swift") && !path.hasSuffix(tokenFile) {
            let source = try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            if offends(source) { offenders.append(path) }
        }
        return offenders.sorted()
    }

    static func numbers(passedTo needle: String, in source: String) -> [Double] {
        var numbers: [Double] = []
        var rest = Substring(source)
        while let opening = rest.range(of: needle) {
            var depth = 1
            var index = opening.upperBound
            var argument = ""
            while index < rest.endIndex, depth > 0 {
                let character = rest[index]
                if character == "(" { depth += 1 }
                if character == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                argument.append(character)
                index = rest.index(after: index)
            }
            numbers.append(contentsOf: Self.literals(in: argument))
            rest = rest[opening.upperBound...]
        }
        return numbers
    }

    private static func literals(in argument: String) -> [Double] {
        let characters = Array(argument)
        var numbers: [Double] = []
        var index = 0
        while index < characters.count {
            guard characters[index].isNumber else {
                index += 1
                continue
            }
            var end = index
            while end < characters.count, characters[end].isNumber
                || (characters[end] == "." && end + 1 < characters.count
                    && characters[end + 1].isNumber) {
                end += 1
            }
            let previous = index > 0 ? characters[index - 1] : " "
            if !(previous.isLetter || previous == "_" || previous == ".") {
                if let value = Double(String(characters[index..<end])) { numbers.append(value) }
            }
            index = end
        }
        return numbers
    }
}

extension DesignTokensTests {
    func testOnlyTheRingTurns() throws {
        XCTAssertEqual(
            try Self.sourcesMatching("SoapOrbit(").filter { $0 != "SoapOrbit.swift" },
            [],
            "only the ring may turn"
        )
    }

    func testNothingStandsInForAnAnswer() throws {
        let needles = [
            "MeasuringMark", "SoapBusyIndicator",
            "ProgressView()", "ProgressView(L(", "ProgressView(\"",
        ]
        for needle in needles {
            XCTAssertEqual(try Self.sourcesMatching(needle), [], needle)
        }
    }
}
