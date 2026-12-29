import Foundation
import XCTest
@testable import CleanerKit

final class ResourceBundleLocatorTests: XCTestCase {
    func testEveryCandidateComesFromADirectoryItWasGiven() {
        let directories = [URL(fileURLWithPath: "/one"), URL(fileURLWithPath: "/two/three")]

        XCTAssertEqual(
            ResourceBundleLocator.candidates(named: "Pack", in: directories).map(\.path),
            ["/one/Pack.bundle", "/two/three/Pack.bundle"]
        )
    }

    func testADirectoryReachedTwiceIsOnePlaceToLook() {
        let directory = URL(fileURLWithPath: "/one")

        XCTAssertEqual(
            ResourceBundleLocator.candidates(named: "Pack", in: [directory, directory]).map(\.path),
            ["/one/Pack.bundle"]
        )
    }

    func testTheMainBundlesResourcesAreSearchedFirst() throws {
        let directories = ResourceBundleLocator.searchDirectories(
            main: .main,
            anchor: Bundle(for: Self.self)
        )

        XCTAssertEqual(directories.first, Bundle.main.resourceURL)
    }

    func testABuildThatIsNotAnApplicationLooksBesideItsOwnBinary() {
        let anchor = Bundle(for: Self.self)
        let directories = ResourceBundleLocator.searchDirectories(main: .main, anchor: anchor)

        XCTAssertEqual(directories.last, anchor.bundleURL.deletingLastPathComponent())
    }

    func testAnApplicationNeverLooksOutsideItself() throws {
        let application = try applicationBundle()
        let directories = ResourceBundleLocator.searchDirectories(
            main: application,
            anchor: application
        )

        XCTAssertFalse(directories.contains(application.bundleURL.deletingLastPathComponent()))
        XCTAssertEqual(directories.first, application.resourceURL)
    }

    func testTheTranslationsAreFoundThroughTheLookup() {
        XCTAssertEqual(
            localizationBundle.bundleURL.lastPathComponent,
            "CleanerKit_CleanerKit.bundle"
        )
    }

    func testNoSourceFileTakesAResourcePathFromTheBuildDirectory() throws {
        let forbidden = ["Bundle\\.module", "#filePath", "#file(?![A-Za-z])", "/\\.build/"]

        var offenders: [String] = []
        for (path, source) in try PackageSources.files() {
            let code = source.replacingOccurrences(of: "//.*", with: "", options: .regularExpression)
            for pattern in forbidden
            where code.range(of: pattern, options: .regularExpression) != nil {
                offenders.append("\(path): \(pattern)")
            }
        }

        XCTAssertEqual(offenders.sorted(), [])
    }

    private func applicationBundle() throws -> Bundle {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("Probe.app")
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("Contents/Resources"),
            withIntermediateDirectories: true
        )
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        return try XCTUnwrap(Bundle(url: url))
    }
}
