import XCTest
@testable import CleanerKit

final class DerivedDataDiscoveryTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("DerivedDataTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func makeDirectory(_ relativePath: String) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testFindsBuildToolRootsThatNoPreferenceRecords() throws {
        _ = try makeDirectory("Library/Developer/XcodeBuildMCP/workspaces/Nova-813206369316/DerivedData")
        _ = try makeDirectory("Library/Developer/XcodeBuildMCP/workspaces/Maps-43f4e7b82908/DerivedData")

        let roots = DerivedDataDiscovery(homeDirectory: home, readXcodeDefault: { _ in nil }).roots()

        XCTAssertEqual(roots.count, 2)
        XCTAssertTrue(roots.allSatisfy { $0.source == .xcodeBuildMCP })
        XCTAssertEqual(roots.map(\.workspaceName), ["Maps", "Nova"])
    }

    func testWorkspaceWithoutDerivedDataIsNotOffered() throws {
        _ = try makeDirectory("Library/Developer/XcodeBuildMCP/workspaces/Empty-000000000000/Logs")

        let roots = DerivedDataDiscovery(homeDirectory: home, readXcodeDefault: { _ in nil }).roots()

        XCTAssertTrue(roots.isEmpty)
    }

    func testFindsTheDefaultXcodeLocation() throws {
        _ = try makeDirectory("Library/Developer/Xcode/DerivedData")

        let roots = DerivedDataDiscovery(homeDirectory: home, readXcodeDefault: { _ in nil }).roots()

        XCTAssertEqual(roots.map(\.source), [.xcodeDefault])
    }

    func testAbsoluteCustomLocationIsUsed() throws {
        let custom = try makeDirectory("Elsewhere/DD")

        let roots = DerivedDataDiscovery(homeDirectory: home) { key in
            key == "IDECustomDerivedDataLocation" ? custom.path : nil
        }.roots()

        XCTAssertEqual(roots.map(\.source), [.xcodeCustomLocation])
        XCTAssertEqual(roots.first?.url.path, custom.path)
    }

    func testRelativeCustomLocationIsRejectedByTheParser() {
        XCTAssertNil(DerivedDataDiscovery.customLocation(from: "Build"))
        XCTAssertNil(DerivedDataDiscovery.customLocation(from: "../Build"))
        XCTAssertNil(DerivedDataDiscovery.customLocation(from: ""))
        XCTAssertNil(DerivedDataDiscovery.customLocation(from: nil))
        XCTAssertEqual(
            DerivedDataDiscovery.customLocation(from: "  /Volumes/Fast/DD  ")?.path,
            "/Volumes/Fast/DD"
        )
    }

    func testTheSameDirectoryIsNotOfferedTwice() throws {
        let shared = try makeDirectory("Library/Developer/Xcode/DerivedData")

        let roots = DerivedDataDiscovery(homeDirectory: home) { key in
            key == "IDECustomDerivedDataLocation" ? shared.path : nil
        }.roots()

        XCTAssertEqual(roots.count, 1)
    }

    func testWorkspaceNameDropsOnlyAHashSuffix() {
        XCTAssertEqual(DerivedDataDiscovery.workspaceName(from: "Nova-813206369316"), "Nova")
        XCTAssertEqual(DerivedDataDiscovery.workspaceName(from: "jarvis-mem-test-0257975ff93f"), "jarvis-mem-test")
        XCTAssertEqual(DerivedDataDiscovery.workspaceName(from: "My-Project"), "My-Project")
        XCTAssertEqual(DerivedDataDiscovery.workspaceName(from: "Plain"), "Plain")
    }
}
