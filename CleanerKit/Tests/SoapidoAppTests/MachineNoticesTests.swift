import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class MachineNoticesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let roomyDisk = DiskReading(freeBytes: 500_000_000_000, totalBytes: 1_000_000_000_000)

    private func memory(_ pressure: MemoryPressure) -> MemoryReading {
        MemoryReading(usedBytes: 1, totalBytes: 48_000_000_000, pressure: pressure)
    }

    private func holder(path: String, gigabytes: Int64, openedDaysAgo: Double = 3) throws -> MemoryHolder {
        try XCTUnwrap(MemoryHolders.group([RunningProcess(
            pid: 42, name: (path as NSString).lastPathComponent, path: path,
            footprintBytes: gigabytes * 1_000_000_000,
            startTime: now.addingTimeInterval(-openedDaysAgo * 86_400).timeIntervalSince1970,
            canSignal: true
        )]).first)
    }

    private func notices(
        memory: MemoryReading? = nil,
        disk: DiskReading? = nil,
        heaviest: MemoryHolder? = nil,
        docker: DockerMemory? = nil,
        idle: Int64 = 0,
        reclaimable: Int64 = 0
    ) -> [MachineNotice] {
        MachineNotices.current(
            memory: memory ?? self.memory(.normal),
            disk: disk ?? roomyDisk,
            heaviest: heaviest,
            docker: docker,
            idleBytes: idle,
            reclaimableBytes: reclaimable,
            now: now
        )
    }

    func testAHealthyMachineSaysNothing() {
        XCTAssertEqual(notices(), [])
    }

    func testSomethingIdleIsOfferedInsteadOfNamingWhoHoldsTheMost() throws {
        let chrome = try holder(path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", gigabytes: 14)

        let notice = try XCTUnwrap(notices(memory: memory(.warning), heaviest: chrome, idle: 9_000_000_000).first)

        XCTAssertEqual(notice.body, L("notice.memory.idle", Int64(9_000_000_000).formattedBytes))
        XCTAssertTrue(notice.offersRelief)
        XCTAssertNil(notice.restartBundlePath)
        XCTAssertEqual(NoticeResponder.userInfo(for: notice)["offersRelief"], "yes")
        XCTAssertEqual(notices(idle: 9_000_000_000), [], "nothing is said while there is room")
    }

    func testAnApplicationHoldingTheMostIsNamedWithItsAgeAndCanBeRestarted() throws {
        let chrome = try holder(path: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", gigabytes: 14)

        let notice = try XCTUnwrap(notices(memory: memory(.warning), heaviest: chrome).first)

        XCTAssertEqual(notice.kind, .memory)
        XCTAssertEqual(notice.title, L("alert.memory.warning"))
        XCTAssertEqual(notice.body, L(
            "notice.memory.app", "Google Chrome", chrome.footprintBytes.formattedBytes,
            RelativeAge.text(for: now.addingTimeInterval(-3 * 86_400), now: now)
        ))
        XCTAssertEqual(notice.restartBundlePath, "/Applications/Google Chrome.app")
        XCTAssertEqual(notice.kind.destination, .module(ScanModule.memory.id))
    }

    func testAProgramOutsideABundleIsNamedButNotRestarted() throws {
        let node = try holder(path: "/opt/homebrew/bin/node", gigabytes: 9)

        let notice = try XCTUnwrap(notices(memory: memory(.critical), heaviest: node).first)

        XCTAssertEqual(notice.title, L("alert.memory.critical"))
        XCTAssertEqual(notice.body, L("notice.memory.program", "node", node.footprintBytes.formattedBytes))
        XCTAssertNil(notice.restartBundlePath)
    }

    func testDockerIsDescribedButNeverOfferedARestart() throws {
        let docker = try holder(path: try Self.fakeDockerBundle() + "/Contents/MacOS/com.docker.backend", gigabytes: 10)
        XCTAssertTrue(docker.isDocker)
        let usage = DockerMemory(allocatedBytes: 16_000_000_000, containersUsedBytes: 3_000_000_000, runningContainers: 4)

        let notice = try XCTUnwrap(notices(memory: memory(.warning), heaviest: docker, docker: usage).first)

        XCTAssertEqual(notice.body, L("notice.memory.docker", docker.footprintBytes.formattedBytes, usage.containersUsedBytes.formattedBytes))
        XCTAssertNil(notice.restartBundlePath)
    }

    func testALowDiskPointsAtWhatCanBeCleaned() throws {
        let low = DiskReading(freeBytes: 8_000_000_000, totalBytes: 1_000_000_000_000)

        let withPile = try XCTUnwrap(notices(disk: low, reclaimable: 30_000_000_000).first)
        XCTAssertEqual(withPile.kind, .disk)
        XCTAssertEqual(withPile.title, L("alert.disk.low", low.freeBytes.formattedBytes))
        XCTAssertEqual(withPile.body, L("notice.disk.reclaimable", Int64(30_000_000_000).formattedBytes))
        XCTAssertEqual(withPile.kind.destination, .screen(.tab(.cleanup)))

        XCTAssertEqual(notices(disk: low).first?.body, L("notice.disk.look"))
    }

    func testAShortageIsSaidOnceAsItSetsInAndNotAgainWithinTheQuietPeriod() {
        XCTAssertTrue(MachineNotices.shouldSay(wasActive: false, lastSaidAt: nil, now: now))
        XCTAssertFalse(MachineNotices.shouldSay(wasActive: true, lastSaidAt: nil, now: now))
        XCTAssertFalse(MachineNotices.shouldSay(wasActive: false, lastSaidAt: now.addingTimeInterval(-3_600), now: now))
        XCTAssertTrue(MachineNotices.shouldSay(
            wasActive: false, lastSaidAt: now.addingTimeInterval(-MachineNotices.quietPeriod), now: now
        ))
    }

    func testAShortageThatLastsIsSaidAgainOnceADay() {
        func says(hoursAgo hours: Double) -> Bool {
            MachineNotices.shouldSay(wasActive: true, lastSaidAt: now.addingTimeInterval(-hours * 3_600), now: now)
        }
        XCTAssertFalse(says(hoursAgo: 13))
        XCTAssertTrue(says(hoursAgo: 24))
    }

    static func fakeDockerBundle() throws -> String {
        let bundle = FileManager.default.temporaryDirectory
            .appendingPathComponent("docker-\(UUID().uuidString)/Docker.app")
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": "com.docker.docker", "CFBundlePackageType": "APPL"]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return bundle.path
    }
}

@MainActor
final class DockerMemoryWatchTests: XCTestCase {
    func testAReadingIsKeptAndAFailureTakesTheCardAway() async {
        let watch = DockerMemoryWatch()
        let usage = DockerMemory(allocatedBytes: 8 << 30, containersUsedBytes: 2 << 30, runningContainers: 3)

        await watch.load { usage }
        XCTAssertEqual(watch.memory, usage)

        await watch.load { throw DockerEndpointError.unsupportedHost("tcp://elsewhere") }
        XCTAssertNil(watch.memory)
    }
}
