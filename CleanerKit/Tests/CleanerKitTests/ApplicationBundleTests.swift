import XCTest
@testable import CleanerKit

final class ApplicationBundleTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ApplicationBundleTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func makeBundle(_ relativePath: String, identifier: String?) throws -> URL {
        let url = root.appendingPathComponent(relativePath)
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        guard let identifier else { return url }
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": identifier], format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return url
    }

    func testTheIdentifiersOfNestedBundlesAreRead() throws {
        let bundle = try makeBundle("Figma.app", identifier: "com.figma.Desktop")
        try makeBundle("Figma.app/Contents/Frameworks/Figma Helper.app", identifier: "com.figma.helper")
        try makeBundle("Figma.app/Contents/Library/FigmaAgent.app", identifier: "com.figma.agent")
        try makeBundle("Figma.app/Contents/Library/LoginItems/Start.app", identifier: "com.figma.login")
        try makeBundle("Figma.app/Contents/XPCServices/Work.xpc", identifier: "com.figma.xpc")

        let read = ApplicationBundleReader.read(bundle, readsSignature: false)

        XCTAssertEqual(read.bundleID, "com.figma.Desktop")
        XCTAssertEqual(
            read.nestedIDs,
            ["com.figma.agent", "com.figma.helper", "com.figma.login", "com.figma.xpc"]
        )
    }

    func testTheWalkDoesNotDescendIntoArbitraryDepths() throws {
        let bundle = try makeBundle("Deep.app", identifier: "com.deep.app")
        try makeBundle(
            "Deep.app/Contents/Resources/Tools/Inner/Hidden.app",
            identifier: "com.deep.hidden"
        )

        XCTAssertEqual(ApplicationBundleReader.read(bundle, readsSignature: false).nestedIDs, [])
    }

    func testAFolderWithNoReadablePlistHasNoIdentifier() throws {
        let bundle = try makeBundle("Broken.app", identifier: nil)

        let read = ApplicationBundleReader.read(bundle, readsSignature: false)

        XCTAssertNil(read.bundleID)
        XCTAssertEqual(read.name, "Broken")
        XCTAssertEqual(read.identifiers, [])
    }

    func testAnIdentifierBelowTheApplicationsIsClaimedAndANeighbourIsNot() {
        let application = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Claude.app"),
            name: "Claude",
            bundleID: "com.anthropic.claudefordesktop"
        )

        XCTAssertTrue(application.claims(identifier: "com.anthropic.claudefordesktop"))
        XCTAssertTrue(application.claims(identifier: "com.anthropic.claudefordesktop.ShipIt"))
        XCTAssertFalse(application.claims(identifier: "com.anthropic.claudefordesktopper"))
        XCTAssertFalse(application.claims(identifier: "com.anthropic.other"))
    }

    func testProductTokensCarryTheNameWithAndWithoutTheMaker() {
        let chrome = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
            name: "Google Chrome",
            bundleID: "com.google.Chrome"
        )

        XCTAssertEqual(chrome.vendorToken, "google")
        XCTAssertEqual(chrome.productTokens, ["googlechrome", "chrome"])
    }

    func testAProductWhoseNameIsNotTheMakersKeepsOneToken() {
        let studio = ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/Android Studio.app"),
            name: "Android Studio",
            bundleID: "com.google.android.studio"
        )

        XCTAssertEqual(studio.productTokens, ["androidstudio"])
    }

    func testAVersionedFolderNameMatchesAndADifferentProductDoesNot() {
        XCTAssertTrue(NameToken.isVersioned("AndroidStudio2025", of: "androidstudio"))
        XCTAssertFalse(NameToken.isVersioned("Chrome for Testing", of: "chrome"))
        XCTAssertFalse(NameToken.isVersioned("Chrome", of: "chrome"))
    }
}
