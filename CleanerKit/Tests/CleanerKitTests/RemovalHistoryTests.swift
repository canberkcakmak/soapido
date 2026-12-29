import XCTest
@testable import CleanerKit

final class RemovalHistoryTests: XCTestCase {
    private var directory: URL!
    private var log: RemovalLog!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("RemovalHistoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        log = RemovalLog(directory: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testTheHistoryComesBackNewestDayFirst() throws {
        let today = Date(timeIntervalSince1970: 1_760_000_000)
        let earlier = today.addingTimeInterval(-3 * 86_400)
        try log.append(Self.record(path: "/a", at: earlier))
        try log.append(Self.record(path: "/b", at: today))

        let history = log.history()

        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?.records.map(\.path), ["/b"])
        XCTAssertEqual(history.last?.records.map(\.path), ["/a"])
    }

    func testADamagedDayIsSkippedAndTheRestStillAnswer() throws {
        let day = Date(timeIntervalSince1970: 1_760_000_000)
        try log.append(Self.record(path: "/good", at: day))
        try Data("not json".utf8).write(
            to: directory.appendingPathComponent("2020-01-02.json")
        )

        let history = log.history()

        XCTAssertEqual(history.map { $0.records.map(\.path) }, [["/good"]])
    }

    func testQuarantinedAndStrayFilesAreNotDays() throws {
        let day = Date(timeIntervalSince1970: 1_760_000_000)
        try log.append(Self.record(path: "/good", at: day))
        try Data("[]".utf8).write(
            to: directory.appendingPathComponent("2020-01-02.corrupt-ABC.json")
        )
        try Data("[]".utf8).write(to: directory.appendingPathComponent("notes.txt"))

        XCTAssertEqual(log.history().count, 1)
    }

    func testADaysFigureIsTheSumOfWhatItsRowsMeasured() throws {
        let day = Date(timeIntervalSince1970: 1_760_000_000)
        try log.append(Self.record(path: "/a", at: day, allocated: 1_000))
        try log.append(Self.record(path: "/b", at: day, allocated: 2_500))

        XCTAssertEqual(log.history().first?.allocatedBytes, 3_500)
    }

    func testOnlyRowsStillInTheTrashCountAsRecoverable() throws {
        let day = Date(timeIntervalSince1970: 1_760_000_000)
        let present = directory.appendingPathComponent("still-here")
        try Data("x".utf8).write(to: present)
        try log.append(Self.record(path: "/a", at: day, trashedURL: present))
        try log.append(
            Self.record(path: "/b", at: day, trashedURL: directory.appendingPathComponent("gone"))
        )

        XCTAssertEqual(log.history().first?.recoverable.map(\.path), ["/a"])
    }

    func testTheTotalsCoverEveryDayEverLogged() throws {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let longAgo = now.addingTimeInterval(-400 * 86_400)
        try log.append(Self.record(path: "/old", at: longAgo, allocated: 5_000))
        try log.append(Self.record(path: "/new", at: now, allocated: 1_000))

        let totals = log.totals(now: now, calendar: Self.calendar)

        XCTAssertEqual(totals.bytes, 6_000)
        XCTAssertEqual(totals.itemCount, 2)
        XCTAssertEqual(totals.firstRemoval, longAgo)
    }

    func testThisMonthCountsOnlyTheCurrentCalendarMonth() throws {
        let now = try XCTUnwrap(Self.calendar.date(from: DateComponents(year: 2026, month: 9, day: 21)))
        let lastMonth = try XCTUnwrap(Self.calendar.date(from: DateComponents(year: 2026, month: 8, day: 31)))
        try log.append(Self.record(path: "/a", at: lastMonth, allocated: 700))
        try log.append(Self.record(path: "/b", at: now, allocated: 300))

        XCTAssertEqual(log.totals(now: now, calendar: Self.calendar).bytesThisMonth, 300)
    }

    func testOnlyBundlesRemovedFromDiskCountAsApplications() throws {
        let day = Date(timeIntervalSince1970: 1_760_000_000)
        try log.append(Self.record(path: "/Applications/Zoom.app", at: day))
        try log.append(Self.record(path: "/Users/x/Library/Caches/zoom", at: day))
        try log.append(Self.record(path: "Old.app", at: day, method: RemovalRecord.callMethod))

        XCTAssertEqual(log.totals(now: day, calendar: Self.calendar).applicationCount, 1)
    }

    func testAnEmptyLogHasNoTotals() {
        let totals = log.totals()

        XCTAssertTrue(totals.isEmpty)
        XCTAssertNil(totals.firstRemoval)
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private static func record(
        path: String,
        at date: Date,
        allocated: Int64 = 100,
        trashedURL: URL? = nil,
        method: String = "trash"
    ) -> RemovalRecord {
        RemovalRecord(
            path: path,
            logicalBytes: allocated,
            allocatedBytes: allocated,
            unreadableFiles: 0,
            cloneStatusUnknownFiles: 0,
            evidence: .certain,
            method: method,
            trashedURL: trashedURL,
            timestamp: date
        )
    }
}
