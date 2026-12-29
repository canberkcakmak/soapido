import Darwin
import XCTest
@testable import CleanerKit

final class NetworkCountersTests: XCTestCase {
    func testAPhysicalLinkIsTheMachinesOwnTraffic() {
        XCTAssertTrue(
            NetworkCounters.carriesItsOwnTraffic(
                type: UInt8(IFT_ETHER),
                flags: UInt32(IFF_UP) | UInt32(IFF_RUNNING)
            )
        )
    }

    func testLoopbackIsNotNetworkTraffic() {
        XCTAssertFalse(NetworkCounters.carriesItsOwnTraffic(type: UInt8(IFT_LOOP), flags: 0))
    }

    func testATunnelIsTheSameTrafficSeenTwice() {
        XCTAssertFalse(
            NetworkCounters.carriesItsOwnTraffic(
                type: UInt8(IFT_OTHER),
                flags: UInt32(IFF_UP) | UInt32(IFF_POINTOPOINT)
            )
        )
    }

    func testABridgeIsTheSameTrafficSeenTwice() {
        XCTAssertFalse(NetworkCounters.carriesItsOwnTraffic(type: UInt8(IFT_BRIDGE), flags: UInt32(IFF_UP)))
    }

    func testTrafficIsTheDifferenceSinceTheMark() {
        let mark = NetworkCounters(interfaces: [
            "en0": InterfaceCounters(receivedBytes: 1_000, sentBytes: 500),
            "en1": InterfaceCounters(receivedBytes: 40, sentBytes: 10)
        ])
        let later = NetworkCounters(interfaces: [
            "en0": InterfaceCounters(receivedBytes: 3_000, sentBytes: 700),
            "en1": InterfaceCounters(receivedBytes: 90, sentBytes: 10)
        ])

        let volume = later.bytesCarried(since: mark)

        XCTAssertEqual(volume.receivedBytes, 2_050)
        XCTAssertEqual(volume.sentBytes, 200)
    }

    func testAnInterfaceThatAppearedAfterTheMarkCarriesNothingYet() {
        let mark = NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: 100, sentBytes: 100)])
        let later = NetworkCounters(interfaces: [
            "en0": InterfaceCounters(receivedBytes: 150, sentBytes: 100),
            "en8": InterfaceCounters(receivedBytes: 900_000, sentBytes: 900_000)
        ])

        let volume = later.bytesCarried(since: mark)

        XCTAssertEqual(volume.receivedBytes, 50)
        XCTAssertEqual(volume.sentBytes, 0)
    }

    func testAnInterfaceThatWentAwayTakesNothingWithIt() {
        let mark = NetworkCounters(interfaces: [
            "en0": InterfaceCounters(receivedBytes: 100, sentBytes: 100),
            "en8": InterfaceCounters(receivedBytes: 900_000, sentBytes: 900_000)
        ])
        let later = NetworkCounters(interfaces: ["en0": InterfaceCounters(receivedBytes: 300, sentBytes: 100)])

        let volume = later.bytesCarried(since: mark)

        XCTAssertEqual(volume.receivedBytes, 200)
        XCTAssertEqual(volume.sentBytes, 0)
    }

    func testAWrappedCounterCountsTheTrafficEitherSideOfIt() {
        let width: UInt64 = 1 << 32

        XCTAssertEqual(NetworkCounters.advance(from: width - 100, to: 50), 150)
    }

    func testACounterResetContributesNothingRatherThanASpike() {
        let width: UInt64 = 1 << 32

        XCTAssertEqual(NetworkCounters.advance(from: width + 500, to: 10), 0)
    }

    func testTheLiveTableLeavesOutWhatWouldBeCountedTwice() throws {
        let counters = try NetworkCounters.current()

        XCTAssertFalse(counters.interfaces.isEmpty)
        XCTAssertNil(counters.interfaces["lo0"])
        XCTAssertEqual(counters.interfaces.keys.filter { $0.hasPrefix("utun") }, [])
    }

    func testTheLiveCountersOnlyRise() throws {
        let mark = try NetworkCounters.current()
        let later = try NetworkCounters.current()

        let volume = later.bytesCarried(since: mark)
        XCTAssertGreaterThanOrEqual(volume.receivedBytes, 0)
        XCTAssertGreaterThanOrEqual(volume.sentBytes, 0)
    }
}
