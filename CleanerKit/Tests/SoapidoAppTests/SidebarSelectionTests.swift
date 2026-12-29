import XCTest
@testable import SoapidoApp

final class SidebarSelectionTests: XCTestCase {
    func testEverySelectionRoundTripsThroughItsRawValue() {
        let selections = AppTab.allCases.map(SidebarSelection.tab) + [.history, .access]
        for selection in selections {
            XCTAssertEqual(SidebarSelection(rawValue: selection.rawValue), selection)
        }
    }

    func testARawValueTheTypeDidNotWriteIsRejected() {
        for rawValue in ["", "tab:", "tab:cache", "module:cache", "section:space", "garbage", "Overview"] {
            XCTAssertNil(SidebarSelection(rawValue: rawValue), rawValue)
        }
    }
}
