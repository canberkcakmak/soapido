import XCTest
@testable import CleanerKit

final class LeftoverInventoryTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("LeftoverInventoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    private func makeDirectory(_ relativePath: String) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(repeating: 3, count: 1_024).write(to: url.appendingPathComponent("data.bin"))
        return url
    }

    private func application(
        name: String,
        identifier: String,
        nested: [String] = []
    ) -> ApplicationBundle {
        ApplicationBundle(
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            name: name,
            bundleID: identifier,
            nestedIDs: nested
        )
    }

    private func sweep(_ installed: InstalledApplications) -> [Leftover] {
        LeftoverInventory(homeDirectory: home).leftovers(notClaimedBy: installed)
    }

    func testAFolderNamedAfterAnIdentifierNobodyClaimsIsALeftover() throws {
        try makeDirectory("Library/Application Support/com.someone.statusboard")

        let found = sweep(InstalledApplications(applications: []))

        XCTAssertEqual(found.map(\.identifier), ["com.someone.statusboard"])
        XCTAssertNil(found.first?.makerStillInstalled)
    }

    func testAHelperInsideAnInstalledApplicationIsNotALeftover() throws {
        try makeDirectory("Library/HTTPStorages/com.figma.agent")
        try makeDirectory("Library/HTTPStorages/com.anthropic.claudefordesktop.ShipIt")

        let installed = InstalledApplications(applications: [
            application(name: "Figma", identifier: "com.figma.Desktop", nested: ["com.figma.agent"]),
            application(name: "Claude", identifier: "com.anthropic.claudefordesktop"),
        ])

        XCTAssertEqual(sweep(installed), [])
    }

    func testAMakerWithSoftwareStillInstalledIsNamedOnTheRow() throws {
        try makeDirectory("Library/Application Support/com.adobe.dunamis")

        let installed = InstalledApplications(applications: [
            application(name: "Adobe Photoshop 2026", identifier: "com.adobe.Photoshop"),
        ])

        XCTAssertEqual(sweep(installed).first?.makerStillInstalled, "Adobe Photoshop 2026")
    }

    func testAppleIdentifiersAreNotSwept() throws {
        try makeDirectory("Library/Application Support/com.apple.sharedfilelist")
        try makeDirectory("Library/Application Support/group.com.apple.notes")

        XCTAssertEqual(sweep(InstalledApplications(applications: [])), [])
    }

    func testAnIncompleteApplicationIndexSweepsNothing() throws {
        try makeDirectory("Library/Application Support/com.someone.statusboard")

        let installed = InstalledApplications(
            applications: [],
            refusedDirectories: [URL(fileURLWithPath: "/Applications")]
        )

        XCTAssertEqual(sweep(installed), [])
    }

    func testWhichNamesReadAsAnIdentifier() {
        XCTAssertEqual(LeftoverInventory.identifier(in: "com.example.notes"), "com.example.notes")
        XCTAssertEqual(
            LeftoverInventory.identifier(in: "com.example.notes.binarycookies"),
            "com.example.notes"
        )
        XCTAssertEqual(
            LeftoverInventory.identifier(in: "com.example.notes.savedState"),
            "com.example.notes"
        )
        XCTAssertNil(LeftoverInventory.identifier(in: "Google"))
        XCTAssertNil(LeftoverInventory.identifier(in: "nomic.ai"))
        XCTAssertNil(LeftoverInventory.identifier(in: "Adobe Photoshop 2026.plist"))
        XCTAssertNil(LeftoverInventory.identifier(in: ".DS_Store"))
        XCTAssertNil(LeftoverInventory.identifier(in: "com..example"))
    }

    func testTheSweptDirectoriesAreTheOnesNoOtherModuleAnswersFor() {
        let names = UninstallerCatalogue(homeDirectory: home)
            .sweptDirectories
            .map(\.directory.lastPathComponent)

        XCTAssertEqual(names, ["Application Support", "HTTPStorages", "WebKit"])
    }
}
