import SwiftUI
import XCTest
@testable import SoapidoApp

final class RightToLeftTests: XCTestCase {
    func testTheDisclosureTurnDoesNotMirrorWithTheInterface() {
        XCTAssertEqual(Brand.disclosureTurn, 90)
    }

    func testAPathIsIsolatedFromTheDirectionOfTheSentenceAroundIt() {
        let path = "/Library/Caches/com.example".displayedFilePath

        XCTAssertTrue(path.hasPrefix("\u{2068}"), path.debugDescription)
        XCTAssertTrue(path.hasSuffix("\u{2069}"), path.debugDescription)
        XCTAssertEqual(
            path.filter { $0 != "\u{2068}" && $0 != "\u{2069}" },
            "/Library/Caches/com.example"
        )
    }

    func testTheIsolatedPathIsStillTheAbbreviatedOne() {
        let home = NSHomeDirectory() + "/Library/Logs"

        XCTAssertEqual(
            home.displayedFilePath.filter { $0 != "\u{2068}" && $0 != "\u{2069}" },
            "~/Library/Logs"
        )
    }
}
