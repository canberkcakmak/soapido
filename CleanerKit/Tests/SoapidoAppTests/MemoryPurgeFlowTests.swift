import CleanerKit
import XCTest
@testable import SoapidoApp

private final class StubHelper: PrivilegedHelperControlling, @unchecked Sendable {
    var current: PrivilegedHelperState
    var afterInstall: PrivilegedHelperState
    var status: Int32 = 0
    var approvesWhileWaiting = false
    private(set) var installs = 0
    private(set) var purges = 0
    private(set) var approvalsOpened = 0

    init(_ current: PrivilegedHelperState, afterInstall: PrivilegedHelperState = .needsApproval) {
        self.current = current
        self.afterInstall = afterInstall
    }

    func state() -> PrivilegedHelperState { current }

    func install() throws -> PrivilegedHelperState {
        installs += 1
        current = afterInstall
        return current
    }

    func openApproval() { approvalsOpened += 1 }

    func waitForApproval() async -> Bool {
        guard approvesWhileWaiting else { return false }
        current = .ready
        return true
    }

    func purgeMemory() async throws -> Int32 {
        purges += 1
        return status
    }
}

@MainActor
final class MemoryPurgeFlowTests: XCTestCase {
    private func store(_ helper: StubHelper) -> CleanerStore {
        CleanerStore(cleaners: [], privilegedHelper: helper)
    }

    func testTheFirstPressInstallsTheHelperAndOpensWhereToAllowIt() async {
        let helper = StubHelper(.notInstalled)
        let store = store(helper)

        await store.purgeMemory()

        XCTAssertEqual(helper.installs, 1)
        XCTAssertEqual(helper.purges, 0)
        XCTAssertEqual(helper.approvalsOpened, 1)
        XCTAssertEqual(store.purgeStatus, .needsApproval)
    }

    func testOnceAllowedTheWaitingPressFreesMemoryWithoutAnother() async {
        let helper = StubHelper(.notInstalled)
        helper.approvesWhileWaiting = true
        let store = store(helper)

        await store.purgeMemory()

        XCTAssertEqual(helper.installs, 1)
        XCTAssertEqual(helper.approvalsOpened, 1)
        XCTAssertEqual(helper.purges, 1)
        XCTAssertEqual(store.helperState, .ready)
        guard case .freed = store.purgeStatus else {
            return XCTFail("expected a measured result, got \(store.purgeStatus)")
        }
    }

    func testTheHelperStateIsReadForThePanel() {
        let store = store(StubHelper(.needsApproval))

        store.refreshHelperState()

        XCTAssertEqual(store.helperState, .needsApproval)
    }

    func testAnAllowedHelperPurgesAndTheResultIsMeasured() async {
        let helper = StubHelper(.ready)
        let store = store(helper)

        await store.purgeMemory()

        XCTAssertEqual(helper.installs, 0)
        XCTAssertEqual(helper.purges, 1)
        guard case .freed = store.purgeStatus else {
            return XCTFail("expected a measured result, got \(store.purgeStatus)")
        }
    }

    func testARefusalFromTheHelperIsShownAsAFailure() async {
        let helper = StubHelper(.ready)
        helper.status = 1
        let store = store(helper)

        await store.purgeMemory()

        XCTAssertEqual(store.purgeStatus, .failed(MemoryPurgeError.refused(exitCode: 1).localizedDescription))
    }

    func testAHelperStillWaitingForApprovalIsNotAskedAgain() async {
        let helper = StubHelper(.needsApproval)
        let store = store(helper)

        await store.purgeMemory()

        XCTAssertEqual(helper.installs, 0)
        XCTAssertEqual(helper.purges, 0)
        XCTAssertEqual(helper.approvalsOpened, 1)
        XCTAssertEqual(store.purgeStatus, .needsApproval)
    }

    func testACopyWithoutTheHelperSaysSo() async {
        let helper = StubHelper(.unavailable)
        let store = store(helper)

        await store.purgeMemory()

        XCTAssertEqual(helper.approvalsOpened, 0)
        XCTAssertEqual(store.purgeStatus, .unavailable)
    }
}
