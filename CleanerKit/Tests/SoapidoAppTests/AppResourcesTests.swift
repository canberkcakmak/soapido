import XCTest
@testable import SoapidoApp

final class AppResourcesTests: XCTestCase {
    func testTheShippedArtworkIsFound() {
        XCTAssertNotNil(AppResources.image(named: "MenuBarIcon"))
        XCTAssertNotNil(AppResources.image(named: "Mark"))
    }

    func testAnImageThatDidNotShipIsAnsweredWithNil() {
        XCTAssertNil(AppResources.image(named: "NotShipped"))
    }
}
