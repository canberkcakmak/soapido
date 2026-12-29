import XCTest
@testable import CleanerKit

final class GradleDaemonActivityTests: XCTestCase {
    private func line(_ time: String, _ text: String) -> String {
        "2026-12-29T\(time)+0300 [INFO] [org.gradle.launcher.daemon.server.DaemonRegistryUpdater] \(text)\n"
    }

    private func latest(_ log: String) -> MemoryHolder.Activity? { GradleDaemonActivity.latest(in: Data(log.utf8)) }

    func testTheLastStateItWroteCounts() throws {
        let busy = line("07:04:41.255", "Marking the daemon as busy, address: [b0 port:61465]")
        let idle = line("07:05:18.447", "Marking the daemon as idle, address: [b0 port:61465]")
        let since = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-29T07:05:18+03:00")).addingTimeInterval(0.447)

        guard case .idle(let date) = latest(busy + idle + line("07:05:28.000", "still here")) else { return XCTFail("not idle") }
        XCTAssertEqual(date.timeIntervalSince(since), 0, accuracy: 0.001)
        XCTAssertNotNil(latest(idle), "the first line of the log")
        XCTAssertEqual(latest(idle + busy + "output of the build"), .working)
    }

    func testALogThatDoesNotSayIsNotTakenForIdle() {
        XCTAssertNil(latest(""))
        XCTAssertNil(latest(line("07:05:18.447", "Daemon is about to start")))
        XCTAssertNil(latest("garbled Marking the daemon as idle, address"))
        XCTAssertEqual(latest("Marking the daemon as "), .working, "cut off while it was being written")
    }

    func testReadsTheLogBesideTheDaemon() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try line("07:04:41.255", "Marking the daemon as busy, address: x")
            .write(to: folder.appendingPathComponent("daemon-70.out.log"), atomically: true, encoding: .utf8)

        XCTAssertEqual(GradleDaemonActivity.read(pid: 70, workingDirectory: folder.path), .working)
        XCTAssertNil(GradleDaemonActivity.read(pid: 71, workingDirectory: folder.path))
        XCTAssertNil(GradleDaemonActivity.read(pid: 70, workingDirectory: nil))
    }
}
