import XCTest
@testable import CleanerKit

final class SystemComponentsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("SystemComponentsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func writeDatabase(_ extensions: [[String: Any]]) throws -> URL {
        let url = root.appendingPathComponent("Library/SystemExtensions/db.plist")
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization
            .data(fromPropertyList: ["extensions": extensions], format: .xml, options: 0)
            .write(to: url)
        return url
    }

    private func tailscaleEntry() -> [String: Any] {
        [
            "identifier": "io.tailscale.ipn.macsys.network-extension",
            "teamID": "W5364U7YZB",
            "state": "activated_enabled",
            "categories": ["com.apple.system_extension.network_extension"],
            "container": ["bundlePath": "/Applications/Tailscale.app"],
            "stagedBundleURL": [
                "relative": "file:///Library/SystemExtensions/F6D1CF14/io.tailscale.ipn.macsys.network-extension.systemextension/",
            ],
        ]
    }

    func testTheDatabaseYieldsTheContainerTheStagedCopyAndTheState() throws {
        let url = try writeDatabase([tailscaleEntry()])

        let records = SystemExtensionDatabase.read(at: url)

        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.containerPath, "/Applications/Tailscale.app")
        XCTAssertEqual(records.first?.state, "activated_enabled")
        XCTAssertEqual(records.first?.teamIdentifier, "W5364U7YZB")
        XCTAssertEqual(records.first?.stagedDirectory?.lastPathComponent, "F6D1CF14")
        XCTAssertTrue(records.first?.isNetworkExtension == true)
    }

    func testAMissingDatabaseIsAnEmptyAnswerRatherThanAFailure() {
        XCTAssertEqual(
            SystemExtensionDatabase.read(at: root.appendingPathComponent("absent.plist")),
            []
        )
    }

    func testAnExtensionIsMatchedToTheApplicationTheRecordNames() throws {
        let records = SystemExtensionDatabase.read(at: try writeDatabase([tailscaleEntry()]))
        let tailscale = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Tailscale.app"),
            name: "Tailscale",
            bundleID: "io.tailscale.ipn.macsys",
            teamIdentifier: "W5364U7YZB"
        )
        let other = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Other.app"),
            name: "Other",
            bundleID: "com.other.app",
            teamIdentifier: "W5364U7YZB"
        )

        XCTAssertEqual(SystemComponentMatch.extensions(records, of: tailscale).count, 1)
        XCTAssertEqual(SystemComponentMatch.extensions(records, of: other), [])
    }

    func testAnExtensionWithNoContainerIsMatchedByTeam() throws {
        var entry = tailscaleEntry()
        entry["container"] = nil
        let records = SystemExtensionDatabase.read(at: try writeDatabase([entry]))
        let sameTeam = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Tailscale.app"),
            name: "Tailscale",
            bundleID: "io.tailscale.ipn.macsys",
            teamIdentifier: "W5364U7YZB"
        )
        let unsigned = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Tailscale.app"),
            name: "Tailscale",
            bundleID: "io.tailscale.ipn.macsys"
        )

        XCTAssertEqual(SystemComponentMatch.extensions(records, of: sameTeam).count, 1)
        XCTAssertEqual(SystemComponentMatch.extensions(records, of: unsigned), [])
    }

    func testAnAudioPlugInIsMatchedByTheMakerWhenTheIdentifierIsNotClaimed() {
        let plugIn = AudioPlugIn(
            url: URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/MSTeamsAudioDevice.driver"),
            bundleID: "com.microsoft.MSTeamsAudioDevice",
            teamIdentifier: nil
        )
        let teams = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Microsoft Teams.app"),
            name: "Microsoft Teams",
            bundleID: "com.microsoft.teams2"
        )
        let unrelated = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Spotify.app"),
            name: "Spotify",
            bundleID: "com.spotify.client"
        )

        XCTAssertEqual(SystemComponentMatch.plugIns([plugIn], of: teams), [plugIn])
        XCTAssertEqual(SystemComponentMatch.plugIns([plugIn], of: unrelated), [])
    }

    func testAPlugInDirectoryIsReadWithoutItsSignatures() throws {
        let directory = root.appendingPathComponent("Library/Audio/Plug-Ins/HAL")
        let plugIn = directory.appendingPathComponent("Demo.driver/Contents")
        try FileManager.default.createDirectory(at: plugIn, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": "com.demo.driver"], format: .xml, options: 0)
            .write(to: plugIn.appendingPathComponent("Info.plist"))

        let found = AudioPlugInInventory.plugIns(in: directory, readsSignatures: false)

        XCTAssertEqual(found.map(\.bundleID), ["com.demo.driver"])
        XCTAssertNil(found.first?.teamIdentifier)
    }
}
