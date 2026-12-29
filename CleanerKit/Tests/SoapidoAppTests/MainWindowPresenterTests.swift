import XCTest
@testable import SoapidoApp

@MainActor
final class MainWindowPresenterTests: XCTestCase {
    func testShowingAsksTheInstalledOpenerForTheMainWindow() {
        var activations = 0
        var requestedIDs: [String] = []
        let presenter = MainWindowPresenter(activate: { activations += 1 })
        presenter.install { id in requestedIDs.append(id) }

        XCTAssertTrue(presenter.show())

        XCTAssertEqual(requestedIDs, [MainWindowID.value])
        XCTAssertEqual(activations, 1)
    }

    func testShowingWithoutAnInstalledOpenerReportsFailure() {
        let presenter = MainWindowPresenter(activate: {})

        XCTAssertFalse(presenter.isInstalled)
        XCTAssertFalse(presenter.show())
    }
}
