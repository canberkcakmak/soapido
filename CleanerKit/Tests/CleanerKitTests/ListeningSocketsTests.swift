import Darwin
import XCTest
@testable import CleanerKit

final class ListeningSocketsTests: XCTestCase {
    private var descriptor: Int32 = -1

    override func tearDown() {
        if descriptor >= 0 { close(descriptor) }
        descriptor = -1
        super.tearDown()
    }

    private func listenOnLoopback() throws -> UInt16 {
        descriptor = socket(AF_INET, SOCK_STREAM, 0)
        try XCTSkipIf(descriptor < 0, "no socket")
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bound, 0, "bind failed: \(errno)")
        XCTAssertEqual(listen(descriptor, 1), 0, "listen failed: \(errno)")

        var assigned = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &assigned) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        return UInt16(bigEndian: assigned.sin_port)
    }

    func testAPortThisProcessListensOnIsReported() throws {
        let port = try listenOnLoopback()

        XCTAssertTrue(
            ListeningSockets.listeningPorts(of: getpid()).contains(port),
            "port \(port) was not reported"
        )
    }

    func testAClosedPortIsNoLongerReported() throws {
        let port = try listenOnLoopback()
        close(descriptor)
        descriptor = -1

        XCTAssertFalse(ListeningSockets.listeningPorts(of: getpid()).contains(port))
    }

    func testAnOutgoingConnectionIsNotReportedAsListening() throws {
        let port = try listenOnLoopback()
        let client = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(client) }
        var target = sockaddr_in()
        target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = port.bigEndian
        target.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(client, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }

        let reported = ListeningSockets.listeningPorts(of: getpid())
        XCTAssertEqual(reported.filter { $0 == port }.count, 1, "reported: \(reported)")
    }
}
