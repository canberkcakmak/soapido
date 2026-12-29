import XCTest
@testable import CleanerKit

final class PermissionInventoryTests: XCTestCase {
    func testTheFoldersAreNotTouchedUntilTheyAreTurnedOn() {
        let reads = Reads()
        let entries = Self.inventory(reads: reads, errno: nil)
            .entries(personalFoldersOn: false)

        XCTAssertEqual(reads.paths, [])
        XCTAssertEqual(
            entries.filter { $0.url != nil }.map(\.status),
            Array(repeating: .notAsked, count: 6)
        )
    }

    func testARefusedFolderReadsAsDeniedAndAnOpenOneAsGranted() {
        let denied = Self.inventory(reads: Reads(), errno: EPERM)
            .entries(personalFoldersOn: true)
        XCTAssertEqual(denied.filter { $0.url != nil }.map(\.status),
                       Array(repeating: .denied, count: 6))

        let granted = Self.inventory(reads: Reads(), errno: nil)
            .entries(personalFoldersOn: true)
        XCTAssertEqual(granted.filter { $0.url != nil }.map(\.status),
                       Array(repeating: .granted, count: 6))
    }

    func testAMissingFolderIsNeitherGrantedNorDenied() {
        let entries = Self.inventory(reads: Reads(), errno: ENOENT)
            .entries(personalFoldersOn: true)
        XCTAssertEqual(entries.filter { $0.url != nil }.map(\.status),
                       Array(repeating: .undetermined, count: 6))
    }

    func testFullDiskAccessLeadsTheListAndCarriesItsOwnAnswer() {
        for (probe, expected) in [
            (FullDiskAccessStatus.granted, PermissionStatus.granted),
            (.notGranted, .denied),
            (.undetermined, .undetermined),
        ] {
            let entries = Self.inventory(reads: Reads(), errno: nil, fullDisk: probe)
                .entries(personalFoldersOn: true)
            XCTAssertEqual(entries.first?.gate, .fullDiskAccess)
            XCTAssertEqual(entries.first?.status, expected)
        }
    }

    private final class Reads: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []
        var paths: [String] { lock.withLock { recorded } }
        func note(_ url: URL) { lock.withLock { recorded.append(url.path) } }
    }

    private static func inventory(
        reads: Reads,
        errno code: Int32?,
        fullDisk: FullDiskAccessStatus = .granted
    ) -> PermissionInventory {
        PermissionInventory(
            home: URL(fileURLWithPath: "/Users/test"),
            fileSystem: AccessFileSystem(
                inspect: { _ in .failure(errnoValue: ENOENT) },
                read: { url, _ in
                    reads.note(url)
                    return code
                }
            ),
            fullDiskAccess: { fullDisk },
            displayName: { $0.lastPathComponent }
        )
    }
}
