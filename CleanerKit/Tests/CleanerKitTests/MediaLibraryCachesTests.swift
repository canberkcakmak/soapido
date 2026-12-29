import XCTest
@testable import CleanerKit

final class MediaLibraryCachesTests: XCTestCase {
    func testTheMusicAndTVFamilyIsRecognised() {
        for name in [
            "com.apple.Music",
            "com.apple.TV",
            "com.apple.iTunes",
            "com.apple.iTunesCloud",
            "com.apple.itunescloudd",
            "com.apple.AMPLibraryAgent",
            "com.apple.AMPDevicesAgent",
            "com.apple.AMPArtworkAgent",
            "com.apple.amp.mediasharingd",
        ] {
            XCTAssertTrue(MediaLibraryCaches.isGated(childNamed: name), name)
        }
    }

    func testAnOrdinaryCacheChildIsNotGated() {
        for name in [
            "Homebrew",
            "com.apple.Safari",
            "com.apple.itunes.altool",
            "com.apple.itunes.swinfo",
            "com.apple.dt.Xcode.ITunesSoftwareService",
            "com.spotify.client",
        ] {
            XCTAssertFalse(MediaLibraryCaches.isGated(childNamed: name), name)
        }
    }

    func testTheNameIsMatchedOnADotBoundary() {
        XCTAssertTrue(MediaLibraryCaches.isGated(childNamed: "com.apple.Music.helper"))
        XCTAssertFalse(MediaLibraryCaches.isGated(childNamed: "com.apple.MusicKit"))
    }

    func testAPathInsideOneOfThemIsRecognised() {
        let home = URL(fileURLWithPath: "/Users/someone")
        XCTAssertTrue(PrivacyGate.isGated(home.appendingPathComponent("Library/Caches/com.apple.Music")))
        XCTAssertTrue(
            PrivacyGate.isGated(
                home.appendingPathComponent("Library/Caches/com.apple.Music/Cache.db")
            )
        )
        XCTAssertFalse(PrivacyGate.isGated(home.appendingPathComponent("Library/Caches/Homebrew")))
    }

    func testTheSameNameOutsideACachesDirectoryIsNotGated() {
        XCTAssertFalse(PrivacyGate.isGated(URL(fileURLWithPath: "/private/tmp/com.apple.Music")))
        XCTAssertFalse(
            PrivacyGate.isGated(URL(fileURLWithPath: "/Users/someone/Library/com.apple.Music"))
        )
    }
}
