import XCTest
@testable import CleanerKit

final class ResidueInventoryTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ResidueInventoryTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    private func makeDirectory(_ relativePath: String, bytes: Int = 4_096) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: url.appendingPathComponent("data.bin"))
        return url
    }

    private func inventory(claiming claimed: [URL] = []) -> ResidueInventory {
        ResidueInventory(homeDirectory: home, claimedByOtherModules: claimed)
    }

    private func application(
        name: String,
        identifier: String,
        nested: [String] = [],
        groups: [String] = [],
        team: String? = nil
    ) -> ApplicationBundle {
        ApplicationBundle(
            url: home.appendingPathComponent("Applications/\(name).app"),
            name: name,
            bundleID: identifier,
            nestedIDs: nested,
            appGroups: groups,
            teamIdentifier: team
        )
    }

    private func paths(_ residue: TargetResidue) -> [String] {
        residue.findings.map(\.url.lastPathComponent).sorted()
    }

    // MARK: - Named exactly after the identifier

    func testAFolderNamedAfterAnIdentifierIsCertainEvidence() throws {
        try makeDirectory("Library/Application Support/com.example.notes")
        try makeDirectory("Library/HTTPStorages/com.example.notes")

        let residue = inventory().residue(
            of: application(name: "Notes", identifier: "com.example.notes"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(residue.findings.count, 2)
        XCTAssertTrue(residue.findings.allSatisfy { $0.evidence == .certain })
    }

    func testTheApplicationsOwnCacheFolderIsCertainEvidence() throws {
        try makeDirectory("Library/Caches/com.example.notes")
        try makeDirectory("Library/Caches/Notes")

        let residue = inventory().residue(
            of: application(name: "Notes", identifier: "com.example.notes"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), ["com.example.notes"])
        XCTAssertEqual(residue.findings.first?.kind, .cache)
        XCTAssertEqual(residue.findings.first?.evidence, .certain)
    }

    func testAHelperInsideTheApplicationIsFoundUnderItsOwnIdentifier() throws {
        try makeDirectory("Library/HTTPStorages/com.example.notes.helper")

        let residue = inventory().residue(
            of: application(
                name: "Notes",
                identifier: "com.example.notes",
                nested: ["com.example.notes.helper"]
            ),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), ["com.example.notes.helper"])
    }

    func testAPreferenceFilePerHostIsFoundByItsIdentifierPrefix() throws {
        let byHost = home.appendingPathComponent("Library/Preferences/ByHost")
        try FileManager.default.createDirectory(at: byHost, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 16)
            .write(to: byHost.appendingPathComponent("com.example.notes.0000-1111.plist"))
        try Data(repeating: 1, count: 16)
            .write(to: byHost.appendingPathComponent("com.example.notesy.0000-1111.plist"))

        let residue = inventory().residue(
            of: application(name: "Notes", identifier: "com.example.notes"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), ["com.example.notes.0000-1111.plist"])
    }

    // MARK: - Danger map 41: a folder named after the maker

    func testAMakerFolderIsNeverOfferedAndOnlyTheProductsOwnChildIs() throws {
        try makeDirectory("Library/Application Support/Google/Chrome", bytes: 11_000)
        try makeDirectory("Library/Application Support/Google/AndroidStudio2025.1.3")
        try makeDirectory("Library/Application Support/Google/GoogleUpdater")

        let residue = inventory().residue(
            of: application(name: "Android Studio", identifier: "com.google.android.studio"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), ["AndroidStudio2025.1.3"])
        XCTAssertFalse(residue.findings.contains { $0.url.lastPathComponent == "Google" })
        XCTAssertEqual(residue.sharedFolders.count, 1)
        XCTAssertEqual(
            residue.sharedFolders.first?.otherEntries.sorted(),
            ["Chrome", "GoogleUpdater"]
        )
    }

    func testAChildOfTheMakerFolderIsStrongEvidenceRatherThanCertain() throws {
        try makeDirectory("Library/Application Support/Google/AndroidStudio2025.1.3")

        let residue = inventory().residue(
            of: application(name: "Android Studio", identifier: "com.google.android.studio"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(residue.findings.first?.evidence, .strong)
    }

    func testAMakerFolderWithNothingElseInItProducesNoSharedRow() throws {
        try makeDirectory("Library/Application Support/Google/AndroidStudio2025.1.3")

        let residue = inventory().residue(
            of: application(name: "Android Studio", identifier: "com.google.android.studio"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(residue.sharedFolders, [])
    }

    // MARK: - Danger map 42: a folder partitioned by bundle identifier

    func testOnlyTheMatchingPartitionOfAFolderKeyedByIdentifierIsOffered() throws {
        try makeDirectory("Library/Application Support/io.branch/com.spotify.client")
        try makeDirectory("Library/Application Support/io.branch/com.other.app")

        let residue = inventory().residue(
            of: application(name: "Spotify", identifier: "com.spotify.client"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), ["com.spotify.client"])
        XCTAssertEqual(
            residue.findings.first?.match,
            .partition(identifier: "com.spotify.client", inside: "io.branch")
        )
        XCTAssertEqual(residue.findings.first?.evidence, .certain)
    }

    // MARK: - Danger map 43: a dot-directory

    func testADotDirectoryMatchesByNameAloneAndSaysSo() throws {
        try makeDirectory(".claude/projects")

        let residue = inventory().residue(
            of: application(name: "Claude", identifier: "com.anthropic.claudefordesktop"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), [".claude"])
        XCTAssertEqual(residue.findings.first?.evidence, .nameOnly)
        XCTAssertEqual(residue.findings.first?.match, .dotDirectory(".claude"))
    }

    func testADotDirectoryWithAnotherNameIsNotClaimed() throws {
        try makeDirectory(".aws")
        try makeDirectory(".private_keys")

        let residue = inventory().residue(
            of: application(name: "Claude", identifier: "com.anthropic.claudefordesktop"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), [])
    }

    func testAPathAnotherModuleListsIsNamedRatherThanOffered() throws {
        let claude = try makeDirectory(".claude/projects")

        let residue = inventory(claiming: [claude.deletingLastPathComponent()]).residue(
            of: application(name: "Claude", identifier: "com.anthropic.claudefordesktop"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), [])
        XCTAssertEqual(residue.claimedElsewhere.map(\.lastPathComponent), [".claude"])
    }

    func testAMediaLibraryCacheIsWithheldAsGatedNotAsClaimed() throws {
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent("Library/Caches/com.apple.Music"),
            withIntermediateDirectories: true
        )

        let residue = inventory().residue(
            of: application(name: "Music", identifier: "com.apple.Music"),
            among: InstalledApplications(applications: [])
        )

        XCTAssertEqual(paths(residue), [])
        XCTAssertEqual(residue.claimedElsewhere, [])
        XCTAssertEqual(residue.gated.map(\.lastPathComponent), ["com.apple.Music"])
    }

    func testDataAnotherInstalledCopyAnswersToIsSharedNotFound() throws {
        try makeDirectory("Library/Application Support/com.example.notes")
        let kept = application(name: "Notes", identifier: "com.example.notes")

        let residue = inventory().residue(
            of: application(name: "Notes 2", identifier: "com.example.notes"),
            among: InstalledApplications(applications: [kept])
        )

        XCTAssertEqual(paths(residue), [])
        XCTAssertEqual(residue.sharedIdentifiers.map(\.url.lastPathComponent), ["com.example.notes"])
        XCTAssertEqual(residue.sharedIdentifiers.first?.otherApplications, [kept.url])
    }

    func testTheChosenApplicationIsNotItsOwnOtherCopy() throws {
        try makeDirectory("Library/Application Support/com.example.notes")
        let notes = application(name: "Notes", identifier: "com.example.notes")

        let residue = inventory().residue(of: notes, among: InstalledApplications(applications: [notes]))

        XCTAssertEqual(paths(residue), ["com.example.notes"])
        XCTAssertEqual(residue.sharedIdentifiers, [])
    }

    // MARK: - Danger map 40: shared group containers

    func testAGroupContainerNamesTheOtherApplicationsThatDeclareIt() {
        let teams = application(
            name: "Microsoft Teams",
            identifier: "com.microsoft.teams2",
            groups: ["UBF8T346G9.com.microsoft.oneauth", "UBF8T346G9.com.microsoft.teams"]
        )
        let outlook = application(
            name: "Microsoft Outlook",
            identifier: "com.microsoft.Outlook",
            groups: ["UBF8T346G9.com.microsoft.oneauth"]
        )

        let residue = inventory().residue(
            of: teams,
            among: InstalledApplications(applications: [teams, outlook])
        )

        let shared = residue.groupContainers.first { $0.group.hasSuffix("oneauth") }
        XCTAssertEqual(shared?.otherApplications, ["Microsoft Outlook"])
        let alone = residue.groupContainers.first { $0.group.hasSuffix("teams") }
        XCTAssertEqual(alone?.otherApplications, [])
    }

    func testAGroupContainerIsNamedWithoutReadingTheFolder() {
        let teams = application(
            name: "Microsoft Teams",
            identifier: "com.microsoft.teams2",
            groups: ["UBF8T346G9.com.microsoft.oneauth"]
        )

        let residue = inventory().residue(
            of: teams,
            among: InstalledApplications(applications: [teams])
        )

        XCTAssertEqual(residue.groupContainers.count, 1)
        XCTAssertEqual(
            residue.groupContainers.first?.url.lastPathComponent,
            "UBF8T346G9.com.microsoft.oneauth"
        )
    }
}
