import XCTest
@testable import CleanerKit
@testable import SoapidoApp

@MainActor
final class InjectedReadersTests: XCTestCase {
    private let noLog = RemovalLog(
        directory: FileManager.default.temporaryDirectory.appendingPathComponent("no-removals-\(UUID().uuidString)")
    )

    func testTheStoreReadsTheDiskAndTheProcessesThroughItsReaders() async {
        let volume = VolumeReading(
            url: URL(fileURLWithPath: "/"),
            name: "Disk",
            totalBytes: 1_000,
            availableBytes: 250,
            isInternal: true,
            isReadOnly: false,
            isBoot: true
        )
        let processes = [Self.process(11, megabytes: 10), Self.process(12, megabytes: 30), Self.process(13, megabytes: 20)]
        let store = CleanerStore(
            cleaners: [],
            listedVolumes: { [volume.url] },
            volumeReadings: { [volume] },
            homeCapacity: { _ in HomeVolumeCapacity(availableBytes: 250, totalBytes: 1_000, volumeURL: volume.url) },
            runningProcesses: { processes },
            removalLog: noLog
        )

        await store.open(scanning: false)

        XCTAssertEqual(store.availableBytes, 250)
        XCTAssertEqual(store.totalBytes, 1_000)
        XCTAssertEqual(store.volumes, [volume])
        XCTAssertNil(store.lastError)
        let holders = await store.memoryHolders(limit: 2)
        XCTAssertEqual(holders.map(\.name), ["process-12", "process-13"])
    }

    func testAVolumeThatCannotBeReadLeavesNoFigureAndSaysWhy() async {
        let store = CleanerStore(
            cleaners: [],
            listedVolumes: { [] },
            volumeReadings: { [] },
            homeCapacity: { url in throw VolumeCapacityError.capacityUnavailable(url) },
            removalLog: noLog
        )

        await store.open(scanning: false)

        XCTAssertNil(store.availableBytes)
        XCTAssertNil(store.totalBytes)
        XCTAssertNotNil(store.lastError)
    }

    func testTheNetworkModelNamesAndRatesWhatItsSourceHandsIt() async throws {
        let model = NetworkModel(
            makeSource: { onSample, _ in TwoReadings(onSample: onSample) },
            executablePath: { _ in "/Applications/Example.app/Contents/MacOS/Example" }
        )

        model.startWatching()
        for _ in 0..<500 where !model.hasSample {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertTrue(model.hasSample)
        XCTAssertEqual(model.applications.map(\.name), ["Example"])
        XCTAssertEqual(model.applications.first?.bundlePath, "/Applications/Example.app")
        XCTAssertEqual(model.rateIn, 1_000, accuracy: 0.001)
        model.stopWatching()
    }

    func testTheNetworkModelCallsAnEmulatorWhatTheMemoryListCallsIt() async throws {
        let model = NetworkModel(
            makeSource: { onSample, _ in TwoReadings(onSample: onSample) },
            executablePath: { _ in "/Users/someone/Library/Android/sdk/emulator/qemu/darwin-aarch64/qemu-system-aarch64-headless" }
        )

        model.startWatching()
        for _ in 0..<500 where !model.hasSample {
            try await Task.sleep(for: .milliseconds(10))
        }

        XCTAssertEqual(model.applications.map(\.name), [L("memory.family.android")])
        model.stopWatching()
    }

    func testTheApplicationIndexListsWhatItsScanFoundByName() async {
        let index = InstalledApplicationIndex(directories: [], scan: { _ in
            ["Zeta", "alpha"].map {
                ApplicationBundle(url: URL(fileURLWithPath: "/Applications/\($0).app"), name: $0, bundleID: "com.example.\($0)")
            }
        })

        await index.refreshIfChanged()

        XCTAssertTrue(index.hasRead)
        XCTAssertEqual(index.applications.map(\.name), ["alpha", "Zeta"])
    }

    private static func process(_ pid: pid_t, megabytes: Int64) -> RunningProcess {
        RunningProcess(
            pid: pid,
            name: "process-\(pid)",
            path: "/usr/local/bin/process-\(pid)",
            footprintBytes: megabytes * 1_000_000,
            startTime: 0,
            canSignal: true
        )
    }
}

private final class TwoReadings: TrafficSource {
    private let onSample: @Sendable ([ProcessTraffic], Date) -> Void

    init(onSample: @escaping @Sendable ([ProcessTraffic], Date) -> Void) {
        self.onSample = onSample
    }

    func start() {
        let start = Date()
        onSample([Self.traffic(bytesIn: 1_000)], start)
        onSample([Self.traffic(bytesIn: 6_000)], start.addingTimeInterval(5))
    }

    func stop() {}

    private static func traffic(bytesIn: Int64) -> ProcessTraffic {
        ProcessTraffic(
            pid: 4_242,
            shortName: "Example",
            bytesIn: bytesIn,
            bytesOut: 0,
            flows: [TrafficFlow(localPort: 50_000, remoteAddress: "17.253.144.10", remotePort: 443, bytesIn: bytesIn, bytesOut: 0)]
        )
    }
}
