import XCTest
@testable import SoapidoApp

final class AppVersionTests: XCTestCase {
    func testTheVersionAndTheBuildAreReadFromTheBundle() throws {
        let bundle = try makeBundle(with: [
            "CFBundleShortVersionString": "1.4.2",
            "CFBundleVersion": "37"
        ])

        let version = AppVersion(bundle: bundle)

        XCTAssertEqual(version.shortVersion, "1.4.2")
        XCTAssertEqual(version.build, "37")
        XCTAssertEqual(version.displayShortVersion, "1.4.2")
        XCTAssertEqual(version.displayBuild, "37")
    }

    func testAMissingOrEmptyKeyShowsTheUnknownMarker() throws {
        let bundle = try makeBundle(with: ["CFBundleShortVersionString": "   "])

        let version = AppVersion(bundle: bundle)

        XCTAssertNil(version.shortVersion)
        XCTAssertNil(version.build)
        XCTAssertEqual(version.displayShortVersion, AppVersion.unknownMarker)
        XCTAssertEqual(version.displayBuild, AppVersion.unknownMarker)
    }

    private func makeBundle(with info: [String: String]) throws -> Bundle {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("soapido-version-\(UUID().uuidString)")
        let bundleURL = root.appendingPathComponent("Fixture.bundle")
        let contents = bundleURL.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let plist = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(Bundle(url: bundleURL))
    }
}
