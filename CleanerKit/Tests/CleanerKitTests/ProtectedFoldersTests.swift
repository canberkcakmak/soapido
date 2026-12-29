import XCTest
@testable import CleanerKit

final class ProtectedFoldersTests: XCTestCase {
    private var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    func testTheGatedHomeFoldersAreRecognised() {
        for name in ["Documents", "Desktop", "Downloads", "Music", "Pictures", "Movies"] {
            XCTAssertTrue(
                PrivacyGate.isGated(home.appendingPathComponent(name)),
                "\(name) must be treated as protected"
            )
        }
    }

    func testSomethingInsideAGatedFolderIsRecognised() {
        XCTAssertTrue(PrivacyGate.isGated(home.appendingPathComponent("Music/iTunes/x.db")))
    }

    func testOrdinaryCacheRootsAreNotProtected() {
        XCTAssertFalse(PrivacyGate.isGated(home.appendingPathComponent("Library/Caches")))
        XCTAssertFalse(PrivacyGate.isGated(home.appendingPathComponent(".npm")))
        XCTAssertFalse(PrivacyGate.isGated(URL(fileURLWithPath: "/private/tmp")))
    }

    func testANeighbourWithASharedPrefixIsNotProtected() {
        XCTAssertFalse(PrivacyGate.isGated(home.appendingPathComponent("Documents-old")))
    }

    func testAPathInsideAGatedFolderNamesTheFolderItself() {
        let home = URL(fileURLWithPath: "/Users/tester")

        for name in ["Documents", "Desktop", "Downloads", "Music", "Pictures", "Movies"] {
            XCTAssertEqual(
                ProtectedFolders.root(
                    containing: home.appendingPathComponent("\(name)/Builds/DerivedData"),
                    inHome: home
                )?.path,
                home.appendingPathComponent(name).path,
                name
            )
        }
    }

    func testAPathInNoGatedFolderNamesNone() {
        let home = URL(fileURLWithPath: "/Users/tester")

        XCTAssertNil(
            ProtectedFolders.root(
                containing: home.appendingPathComponent("Library/Caches/pip"),
                inHome: home
            )
        )
    }

    func testASymlinkIntoAGatedFolderIsRefused() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ProtectedFoldersTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let link = directory.appendingPathComponent("shortcut")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home.appendingPathComponent("Music"))

        XCTAssertTrue(PrivacyGate.isGated(link))
    }
}
