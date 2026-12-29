import XCTest
@testable import CleanerKit

final class VolumeCapacityTests: XCTestCase {
    private func makeDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("VolumeCapacityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testAvailableBytesIsPositiveForHomeDirectory() throws {
        let available = try VolumeCapacity.availableBytes(for: FileManager.default.homeDirectoryForCurrentUser)
        XCTAssertGreaterThan(available, 0)
    }

    func testVolumeURLOfAPathOnTheBootVolumeIsTheRoot() throws {
        let volume = try XCTUnwrap(VolumeCapacity.volumeURL(for: try makeDirectory()))

        XCTAssertEqual(volume.path, "/")
    }

    func testMeasureGainsReportsFreedBytesAfterDeletingAFile() throws {
        let directory = try makeDirectory()
        let file = directory.appendingPathComponent("big.bin")
        try Data(repeating: 9, count: 200_000_000).write(to: file)
        let volume = try XCTUnwrap(VolumeCapacity.volumeURL(for: directory))

        let gains = VolumeCapacity.measureGains(at: [VolumeTarget(url: volume, name: nil)]) {
            try? FileManager.default.removeItem(at: file)
        }

        XCTAssertEqual(gains.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(gains.first?.gainBytes), 100_000_000)
        XCTAssertNil(gains.first?.failure)
    }

    func testAVolumeThatCannotBeReadLosesItsFigureButNotTheWork() throws {
        let directory = try makeDirectory()
        let volume = try XCTUnwrap(VolumeCapacity.volumeURL(for: directory))
        let missing = directory.appendingPathComponent("no-such-volume")
        var didRun = false

        let gains = VolumeCapacity.measureGains(at: [
            VolumeTarget(url: missing, name: nil),
            VolumeTarget(url: volume, name: "boot"),
        ]) {
            didRun = true
        }

        XCTAssertTrue(didRun)
        XCTAssertNil(gains.first?.gainBytes)
        XCTAssertNotNil(gains.first?.failure)
        XCTAssertNotNil(gains.last?.gainBytes)
    }

    func testEachVolumeIsMeasuredAgainstItsOwnReading() {
        let boot = URL(fileURLWithPath: "/")
        let external = URL(fileURLWithPath: "/Volumes/Test")
        let readings = Readings(values: [
            boot.path: [1_000, 1_000],
            external.path: [1_000, 51_000],
        ])

        let gains = VolumeCapacity.measureGains(
            at: [VolumeTarget(url: boot, name: "boot"), VolumeTarget(url: external, name: "external")],
            using: VolumeProbe(
                volumeURL: { $0 },
                volumeName: { _ in nil },
                availableBytes: { try readings.next(for: $0) }
            ),
            during: {}
        )

        XCTAssertEqual(gains.map(\.gainBytes), [0, 50_000])
        XCTAssertEqual(gains.map(\.volumeName), ["boot", "external"])
    }
}

private final class Readings: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: [Int64]]

    init(values: [String: [Int64]]) {
        self.values = values
    }

    func next(for url: URL) throws -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        guard var remaining = values[url.path], !remaining.isEmpty else {
            throw VolumeCapacityError.capacityUnavailable(url)
        }
        let value = remaining.removeFirst()
        values[url.path] = remaining
        return value
    }
}
