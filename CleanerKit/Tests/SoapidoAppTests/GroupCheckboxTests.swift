import AppKit
import XCTest
@testable import SoapidoApp

final class GroupSelectionTests: XCTestCase {
    func testAGroupWithSomeRowsTickedIsNeitherTickedNorEmpty() {
        XCTAssertEqual(GroupSelection(selected: 2, of: 5).controlState, .mixed)
    }

    func testAGroupIsTickedOnlyWhenEveryRowUnderItIs() {
        XCTAssertEqual(GroupSelection(selected: 5, of: 5).controlState, .on)
        XCTAssertEqual(GroupSelection(selected: 0, of: 5).controlState, .off)
    }

    func testOneClickTakesTheWholeGroupUnlessItAlreadyHasIt() {
        XCTAssertTrue(GroupSelection(selected: 0, of: 5).selectsEverythingWhenPressed)
        XCTAssertTrue(GroupSelection(selected: 2, of: 5).selectsEverythingWhenPressed)
        XCTAssertFalse(GroupSelection(selected: 5, of: 5).selectsEverythingWhenPressed)
    }

    func testAGroupWithNothingToTickIsNotTicked() {
        XCTAssertEqual(GroupSelection(selected: 0, of: 0).controlState, .off)
    }
}
