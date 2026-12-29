import XCTest
@testable import CleanerKit

final class AIPermissionCleanerTests: XCTestCase {
    private func grant(
        _ service: String,
        _ client: String,
        auth: Int = 2,
        isPath: Bool = false
    ) -> TCCGrant {
        TCCGrant(service: service, client: client, clientIsPath: isPath, authValue: auth)
    }

    private func makeCleaner(_ grants: [TCCGrant], exists: @escaping @Sendable (String) -> Bool = { _ in true }) -> AIPermissionCleaner {
        AIPermissionCleaner(readGrants: { grants }, clientExists: exists)
    }

    func testOnlyAIToolsAreListed() async {
        let result = await makeCleaner([
            grant("kTCCServiceSystemPolicyDocumentsFolder", "com.todesktop.230313mzl4w4u92"),
            grant("kTCCServiceCamera", "com.apple.Safari"),
            grant("kTCCServiceMicrophone", "us.zoom.xos"),
        ]).scan()

        let rows = result.items.filter { $0.groupID == PermissionGroup.granted }
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(try XCTUnwrap(rows.first).title.contains("Cursor"))
    }

    func testAGrantHeldBySomethingThatIsGoneIsItsOwnFinding() async {
        let ghost = "/private/tmp/claude-501/-Users-someone/8291a911/scratchpad/probebin"
        let result = await makeCleaner(
            [grant("kTCCServiceMediaLibrary", ghost, isPath: true)],
            exists: { _ in false }
        ).scan()

        let row = try? XCTUnwrap(result.items.first { $0.groupID == PermissionGroup.stale })
        XCTAssertNotNil(row)
        XCTAssertNotNil(row?.warning)
    }

    func testAGrantHeldBySomethingStillPresentIsNotAFinding() async {
        let live = "/Users/someone/.local/share/claude/versions/2.1.195"
        let result = await makeCleaner([grant("kTCCServiceAppleEvents", live, isPath: true)]).scan()

        XCTAssertTrue(result.items.filter { $0.groupID == PermissionGroup.stale }.isEmpty)
        XCTAssertFalse(result.items.filter { $0.groupID == PermissionGroup.granted }.isEmpty)
    }

    func testWhatWasRefusedIsListedApartFromWhatWasGranted() async {
        let result = await makeCleaner([
            grant("kTCCServicePhotos", "com.anthropic.claude-code", auth: 0),
        ]).scan()

        XCTAssertFalse(result.items.filter { $0.groupID == PermissionGroup.denied }.isEmpty)
        XCTAssertTrue(result.items.filter { $0.groupID == PermissionGroup.granted }.isEmpty)
    }

    func testNoRowOffersToRemoveAnything() async {
        let result = await makeCleaner([
            grant("kTCCServiceSystemPolicyAllFiles", "com.todesktop.230313mzl4w4u92"),
        ]).scan()

        for item in result.items {
            guard case .notRemovable = item.method else {
                return XCTFail("\(item.id) offers a removal")
            }
        }
    }
}
