import XCTest
@testable import CleanerKit

final class TrashInventoryTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var volume: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("TrashInventoryTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        volume = root.appendingPathComponent("Volumes/Yedek")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeEntry(_ relativePath: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 1, count: 16).write(to: url)
        return url
    }

    private func makeInventory(
        userID: uid_t = 501,
        volumes: [TrashInventory.MountedVolume]
    ) -> TrashInventory {
        TrashInventory(homeDirectory: home, userID: userID, volumes: { volumes })
    }

    private func bins(_ inventory: TrashInventory) -> [TrashBin] {
        inventory.candidates().compactMap { inventory.bin(at: $0) }
    }

    func testHomeTrashAndVolumeTrashBothProduceABin() throws {
        try makeEntry(".Trash/old.dmg", in: home)
        try makeEntry(".Trashes/501/report.pdf", in: volume)

        let found = bins(makeInventory(volumes: [(url: volume, name: "Yedek", isReadOnly: false)]))

        XCTAssertEqual(found.count, 2)
        let homeBin = try XCTUnwrap(found.first { $0.isHomeTrash })
        let volumeBin = try XCTUnwrap(found.first { !$0.isHomeTrash })
        XCTAssertNil(homeBin.volumeName)
        XCTAssertEqual(volumeBin.volumeName, "Yedek")
        XCTAssertEqual(volumeBin.entries.map(\.lastPathComponent), ["report.pdf"])
    }

    func testAnotherUsersBinIsNotOurs() throws {
        try makeEntry(".Trashes/502/stranger.zip", in: volume)

        let found = bins(makeInventory(volumes: [(url: volume, name: "Yedek", isReadOnly: false)]))

        XCTAssertTrue(found.isEmpty)
    }

    func testOneVolumeReachedThroughTwoPathsYieldsOneBin() throws {
        try makeEntry(".Trashes/501/a.bin", in: volume)
        let alias = root.appendingPathComponent("Volumes/Ayni")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: volume)

        let found = bins(makeInventory(volumes: [
            (url: volume, name: "Yedek", isReadOnly: false),
            (url: alias, name: "Ayni", isReadOnly: false),
        ]))

        XCTAssertEqual(found.count, 1)
    }

    func testEmptyTrashProducesNoBin() throws {
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".Trash"),
            withIntermediateDirectories: true
        )

        XCTAssertTrue(bins(makeInventory(volumes: [])).isEmpty)
    }

    func testHiddenEntryIsListed() throws {
        try makeEntry(".Trash/.hidden-leftover", in: home)

        let found = bins(makeInventory(volumes: []))

        XCTAssertEqual(found.first?.entries.map(\.lastPathComponent), [".hidden-leftover"])
    }

    func testReadOnlyVolumesAreDropped() {
        let eligible = TrashInventory.eligibleVolumes(from: [
            (url: URL(fileURLWithPath: "/Volumes/Yazilabilir"), name: "Yazilabilir", isReadOnly: false),
            (url: URL(fileURLWithPath: "/Volumes/Imaj"), name: "Imaj", isReadOnly: true),
        ])

        XCTAssertEqual(eligible.map(\.name), ["Yazilabilir"])
    }
}
