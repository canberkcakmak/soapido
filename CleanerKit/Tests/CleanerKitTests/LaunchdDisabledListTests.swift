import XCTest
@testable import CleanerKit

final class LaunchdDisabledListTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("launchd-disabled-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: LaunchdDisabledList.directory(root: root),
            withIntermediateDirectories: true
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ table: [String: Bool], for domain: LaunchdDomain, userID: uid_t = 501) throws {
        let url = LaunchdDisabledList.url(for: domain, userID: userID, root: root)
        let data = try PropertyListSerialization.data(
            fromPropertyList: table,
            format: .xml,
            options: 0
        )
        try data.write(to: url)
    }

    func testARecordedLabelIsEnabledOrDisabledAndAnAbsentOneIsNeither() throws {
        try write(["com.example.on": false, "com.example.off": true], for: .gui)

        let (list, failures) = LaunchdDisabledList.read(userID: 501, root: root)

        XCTAssertEqual(failures.count, 0)
        XCTAssertEqual(list.state(of: "com.example.on", in: .gui), .enabled)
        XCTAssertEqual(list.state(of: "com.example.off", in: .gui), .disabled)
        XCTAssertEqual(list.state(of: "com.example.never-seen", in: .gui), .unrecorded)
    }

    func testAnAbsentFileIsAnEmptyRecordRatherThanAFailure() {
        let (list, failures) = LaunchdDisabledList.read(userID: 501, root: root)

        XCTAssertEqual(failures.count, 0)
        XCTAssertEqual(list.labels(in: .gui), [])
        XCTAssertEqual(list.state(of: "com.example", in: .gui), .unrecorded)
    }

    func testAFileThatIsNotATableOfFlagsIsReportedAsAFailure() throws {
        let url = LaunchdDisabledList.url(for: .gui, userID: 501, root: root)
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["com.example": "yes"],
            format: .xml,
            options: 0
        )
        try data.write(to: url)

        let (list, failures) = LaunchdDisabledList.read(userID: 501, root: root)

        XCTAssertEqual(failures.count, 1)
        XCTAssertEqual(list.labels(in: .gui), [])
    }

    func testTheTwoDomainsAreReadSeparately() throws {
        try write(["com.example": true], for: .gui)
        try write(["com.other": true], for: .system)

        let (list, _) = LaunchdDisabledList.read(userID: 501, root: root)

        XCTAssertEqual(list.state(of: "com.example", in: .gui), .disabled)
        XCTAssertEqual(list.state(of: "com.example", in: .system), .unrecorded)
        XCTAssertEqual(list.state(of: "com.other", in: .system), .disabled)
    }

    func testTheSystemDomainIsTheOneThatNeedsAnAdministrator() {
        XCTAssertFalse(LaunchdDomain.gui.requiresAdministrator)
        XCTAssertTrue(LaunchdDomain.system.requiresAdministrator)
        XCTAssertEqual(LaunchdDomain.gui.target(userID: 501), "gui/501")
        XCTAssertEqual(LaunchdDomain.system.target(userID: 501), "system")
    }
}
