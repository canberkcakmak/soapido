import XCTest
@testable import CleanerKit

final class VolumeReadingTests: XCTestCase {
    func testTheBootDiskComesFirstAndTheRestAreOrderedByName() {
        let sorted = MountedVolumes.sorted([
            Self.reading(name: "Untitled"),
            Self.reading(name: "Macintosh HD", isBoot: true),
            Self.reading(name: "Game Drive"),
        ])
        XCTAssertEqual(sorted.map(\.name), ["Macintosh HD", "Game Drive", "Untitled"])
    }

    func testUsedBytesNeverGoesBelowZero() {
        let odd = Self.reading(name: "Odd", total: 100, available: 400)
        XCTAssertEqual(odd.usedBytes, 0)
    }

    private static func reading(
        name: String,
        total: Int64 = 1_000,
        available: Int64 = 400,
        isBoot: Bool = false
    ) -> VolumeReading {
        VolumeReading(
            url: URL(fileURLWithPath: "/Volumes/\(name)"),
            name: name,
            totalBytes: total,
            availableBytes: available,
            isInternal: isBoot,
            isReadOnly: false,
            isBoot: isBoot
        )
    }
}
