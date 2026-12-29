import XCTest
@testable import CleanerKit

final class PrivacyGateTests: XCTestCase {
    private var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    func testEverythingBeneathAnExplicitGatedRootIsAllowed() {
        let downloads = home.appendingPathComponent("Downloads")
        XCTAssertTrue(PrivacyGate.mayDescend(to: downloads.appendingPathComponent("a.zip"), fromRoot: downloads))
        XCTAssertTrue(PrivacyGate.mayDescend(to: downloads, fromRoot: downloads))
    }

    func testAnOrdinaryRootMayNotStepIntoAGatedFolder() {
        let temporary = URL(fileURLWithPath: "/private/tmp")
        XCTAssertFalse(PrivacyGate.mayDescend(to: home.appendingPathComponent("Music"), fromRoot: temporary))
        XCTAssertTrue(PrivacyGate.mayDescend(to: temporary.appendingPathComponent("x"), fromRoot: temporary))
    }

    func testOneGatedRootDoesNotOpenTheOtherGatedFolders() {
        let downloads = home.appendingPathComponent("Downloads")
        for name in ["Documents", "Desktop", "Music", "Pictures", "Movies"] {
            XCTAssertFalse(
                PrivacyGate.mayDescend(to: home.appendingPathComponent(name), fromRoot: downloads),
                name
            )
        }
    }

    func testARootThatMerelyContainsAGatedFolderDoesNotOpenIt() {
        XCTAssertFalse(PrivacyGate.mayDescend(to: home.appendingPathComponent("Documents"), fromRoot: home))
    }

    func testAPathThatLeavesTheRootLosesTheRootsAllowance() {
        let downloads = home.appendingPathComponent("Downloads")
        XCTAssertFalse(
            PrivacyGate.mayDescend(to: downloads.appendingPathComponent("../Documents"), fromRoot: downloads)
        )
    }

    func testAMediaLibraryCacheIsGatedLikeAPersonalFolder() {
        let music = home.appendingPathComponent("Library/Caches/com.apple.Music")
        XCTAssertTrue(PrivacyGate.isGated(music))
        XCTAssertFalse(PrivacyGate.mayDescend(to: music, fromRoot: URL(fileURLWithPath: "/private/tmp")))
        XCTAssertFalse(PrivacyGate.mayDescend(to: music, fromRoot: home.appendingPathComponent("Library/Caches")))
        XCTAssertTrue(PrivacyGate.mayDescend(to: music.appendingPathComponent("Cache.db"), fromRoot: music))
    }

    func testDescentIntoAGatedFolderIsRefusedAndCounted() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ProtectedDescentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("music"),
            withDestinationURL: home.appendingPathComponent("Music")
        )

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: directory)

        XCTAssertEqual(sizer.skippedProtectedPaths, 1)
    }

    func testAGatedFolderInsideAWalkIsNeverOpened() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("GatedFolderTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["com.apple.Music/a.db", "com.apple.Music/deep/b.db", "Homebrew/c.bin"] {
            let file = directory.appendingPathComponent("Library/Caches/\(name)")
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(repeating: 1, count: 4_096).write(to: file)
        }

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: directory)

        XCTAssertEqual(sizer.skippedProtectedPaths, 1)
        XCTAssertEqual(sizer.countedFiles, 1)
    }

    func testDescentIntoAMediaLibraryCacheIsRefusedAndCounted() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("MediaDescentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("music-cache"),
            withDestinationURL: home.appendingPathComponent("Library/Caches/com.apple.Music")
        )

        var sizer = DeduplicatingSizer()
        sizer.addRecursively(url: directory)

        XCTAssertEqual(sizer.skippedProtectedPaths, 1)
    }
}
