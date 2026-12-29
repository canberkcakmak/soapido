import XCTest
@testable import CleanerKit

final class DownloadsInventoryTests: XCTestCase {
    private var root: URL!
    private var downloads: URL!
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DownloadsInventoryTests-\(UUID().uuidString)")
        downloads = root.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeFile(_ name: String) throws -> URL {
        let url = downloads.appendingPathComponent(name)
        try Data(repeating: 9, count: 32).write(to: url)
        return url
    }

    private func inventory(ages: [String: TimeInterval]) -> DownloadsInventory {
        let reference = reference
        return DownloadsInventory(
            downloadsDirectory: downloads,
            now: { reference },
            readDates: { url in
                guard let age = ages[url.lastPathComponent] else { return (nil, nil) }
                return (reference.addingTimeInterval(-age), nil)
            }
        )
    }

    private static let day: TimeInterval = 24 * 60 * 60

    func testTheAddedDateIsPreferredAndTheModificationDateIsTheFallback() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let added = now.addingTimeInterval(-100)
        let modified = now.addingTimeInterval(-500)

        let preferred = DownloadsInventory.age(addedDate: added, modifiedDate: modified, now: now)
        let fallback = DownloadsInventory.age(addedDate: nil, modifiedDate: modified, now: now)
        let neither = DownloadsInventory.age(addedDate: nil, modifiedDate: nil, now: now)

        XCTAssertEqual(preferred?.interval, 100)
        XCTAssertFalse(preferred?.usedModificationDate ?? true)
        XCTAssertEqual(fallback?.interval, 500)
        XCTAssertTrue(fallback?.usedModificationDate ?? false)
        XCTAssertNil(neither)
    }

    func testOnlyEntriesPastTheThresholdAreListed() throws {
        try makeFile("recent.dmg")
        try makeFile("forgotten.zip")

        let entries = inventory(ages: [
            "recent.dmg": 10 * Self.day,
            "forgotten.zip": 40 * Self.day,
        ]).staleEntries()

        XCTAssertEqual(entries.map { $0.url.lastPathComponent }, ["forgotten.zip"])
        XCTAssertEqual(entries.first?.ageDays, 40)
    }

    func testHiddenEntriesAreLeftAlone() throws {
        try makeFile(".DS_Store")

        XCTAssertTrue(inventory(ages: [".DS_Store": 400 * Self.day]).staleEntries().isEmpty)
    }

    func testEntriesComeBackOldestFirst() throws {
        try makeFile("a.zip")
        try makeFile("b.zip")

        let entries = inventory(ages: [
            "a.zip": 40 * Self.day,
            "b.zip": 90 * Self.day,
        ]).staleEntries()

        XCTAssertEqual(entries.map { $0.url.lastPathComponent }, ["b.zip", "a.zip"])
    }

    func testAnEntryWithNeitherDateIsNotJudged() throws {
        try makeFile("undated.bin")

        XCTAssertTrue(inventory(ages: [:]).staleEntries().isEmpty)
    }
}
