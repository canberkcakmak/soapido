import ServiceManagement
import XCTest
@testable import SoapidoApp

@MainActor
final class LoginItemControllerTests: XCTestCase {
    func testTurningItOnRegistersOnceAndReportsEnabled() {
        let service = FakeLoginItem(status: .notRegistered)
        let controller = LoginItemController(service: service)

        controller.setEnabled(true)

        XCTAssertEqual(service.registerCalls, 1)
        XCTAssertTrue(controller.isEnabled)
        XCTAssertNil(controller.failure)
    }

    func testAFailedRegistrationLeavesTheToggleOffAndSaysWhy() {
        let service = FakeLoginItem(status: .notRegistered, failsToRegister: true)
        let controller = LoginItemController(service: service)

        controller.setEnabled(true)

        XCTAssertFalse(controller.isEnabled)
        XCTAssertNotNil(controller.failure)
    }

    func testAMessageFromAnEarlierFailureDoesNotOutliveIt() {
        let service = FakeLoginItem(status: .notRegistered, failsToRegister: true)
        let controller = LoginItemController(service: service)
        controller.setEnabled(true)
        XCTAssertNotNil(controller.failure)

        service.failsToRegister = false
        controller.setEnabled(true)

        XCTAssertNil(controller.failure)
        XCTAssertTrue(controller.isEnabled)
    }
}

private struct LoginItemFailure: Error {}

private final class FakeLoginItem: LoginItemRegistering, @unchecked Sendable {
    private let lock = NSLock()
    private var currentStatus: SMAppService.Status
    private(set) var registerCalls = 0
    var failsToRegister: Bool

    init(status: SMAppService.Status, failsToRegister: Bool = false) {
        self.currentStatus = status
        self.failsToRegister = failsToRegister
    }

    func status() -> SMAppService.Status {
        lock.withLock { currentStatus }
    }

    func register() throws {
        try lock.withLock {
            registerCalls += 1
            if failsToRegister { throw LoginItemFailure() }
            currentStatus = .enabled
        }
    }

    func unregister() throws {
        lock.withLock { currentStatus = .notRegistered }
    }
}
