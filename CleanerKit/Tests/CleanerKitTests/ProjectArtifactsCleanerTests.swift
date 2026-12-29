import XCTest
@testable import CleanerKit

final class ProjectArtifactsCleanerTests: XCTestCase {
    private var home: URL!
    private let reference = Date(timeIntervalSince1970: 1_800_000_000)
    private static let day: TimeInterval = 24 * 60 * 60

    override func setUpWithError() throws {
        home = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ProjectArtifactsCleanerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    @discardableResult
    private func make(_ relativePath: String, bytes: Int = 4_096) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 1, count: bytes).write(to: url)
        return url
    }

    private func age(_ relativePath: String, by age: TimeInterval) throws {
        let root = home.appendingPathComponent(relativePath)
        let date = reference.addingTimeInterval(-age)
        var paths = [root.path]
        if let walker = FileManager.default.enumerator(atPath: root.path) {
            for case let relative as String in walker { paths.append(root.appendingPathComponent(relative).path) }
        }
        for path in paths {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
        }
    }

    private func scan(personal: Bool = false) async -> ScanResult {
        let reference = reference
        return await ProjectArtifactsCleaner(
            homeDirectory: home,
            scansPersonalFolders: personal,
            now: { reference }
        ).scan()
    }

    private func rows(_ result: ScanResult) -> [CleanupItem] {
        result.items.filter { $0.groupID == ProjectGroup.stale }
    }

    func testAnUntouchedProjectOffersItsRebuildableFoldersUnselected() async throws {
        try make("Projects/site/package.json")
        try make("Projects/site/node_modules/left-pad/index.js", bytes: 20_000)
        try make("Projects/site/.next/cache/page", bytes: 8_000)
        try make("Projects/site/src/index.ts")
        try age("Projects/site", by: 30 * Self.day)

        let found = rows(await scan())
        let row = try XCTUnwrap(found.first)

        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(Set(row.removalPaths.map(\.lastPathComponent)), ["node_modules", ".next"])
        XCTAssertFalse(row.removalPaths.contains { $0.lastPathComponent == "src" })
        XCTAssertGreaterThanOrEqual(row.reclaimableBytes ?? 0, 28_000)
    }

    func testAProjectUsedThisWeekIsCountedButNotOffered() async throws {
        try make("Projects/app/package.json")
        try make("Projects/app/node_modules/x/index.js")
        try age("Projects/app", by: 30 * Self.day)
        try make("Projects/app/package-lock.json")
        try age("Projects/app/package-lock.json", by: 2 * Self.day)

        let result = await scan()

        XCTAssertTrue(rows(result).isEmpty)
        XCTAssertNotNil(result.items.first { $0.id == "project.note.active" })
    }

    func testAnEditedSourceFileKeepsTheProjectActiveWithoutAnyCommit() async throws {
        try make("Projects/app/package.json")
        try make("Projects/app/node_modules/x/index.js")
        try make("Projects/app/src/components/Header.tsx")
        try age("Projects/app", by: 30 * Self.day)
        try age("Projects/app/src/components/Header.tsx", by: 1 * Self.day)

        let found = rows(await scan())
        XCTAssertTrue(found.isEmpty)
    }

    func testAChangeInsideARebuiltFolderDoesNotCountAsWork() async throws {
        try make("Projects/app/package.json")
        try make("Projects/app/src/index.ts")
        try make("Projects/app/node_modules/x/index.js")
        try age("Projects/app", by: 30 * Self.day)
        try age("Projects/app/node_modules/x/index.js", by: 1 * Self.day)

        let found = rows(await scan())
        XCTAssertEqual(found.count, 1)
    }

    func testAFolderNamedLikeAnArtifactWithoutItsMarkerIsNotOffered() async throws {
        try make("Projects/notes/build/output.txt")
        try make("Projects/notes/vendor/lib.php")
        try make("Projects/notes/composer.json")
        try age("Projects/notes", by: 30 * Self.day)

        let found = rows(await scan())
        XCTAssertTrue(found.isEmpty)
    }

    func testTheFoldersXcodeBuiltIntoAreOffered() async throws {
        try makeXcodeBuildFolder("App/.output", usedAgo: 30 * Self.day)
        try makeXcodeBuildFolder("App/build/DerivedData", usedAgo: 30 * Self.day)
        try age("App", by: 30 * Self.day)

        let found = rows(await scan())
        let row = try XCTUnwrap(found.first)

        XCTAssertEqual(Set(row.removalPaths.map(\.lastPathComponent)), [".output", "DerivedData"])
        XCTAssertGreaterThan(row.reclaimableBytes ?? 0, 0)
    }

    func testABuildThisWeekKeepsTheProjectActive() async throws {
        try makeXcodeBuildFolder("App/.output", usedAgo: Self.day)
        try age("App", by: 30 * Self.day)

        let result = await scan()

        XCTAssertTrue(rows(result).isEmpty)
        XCTAssertTrue(result.items.contains { $0.id == "project.note.active" })
    }

    func testTheWalkLeavesNothingBehindInMemory() throws {
        try make("App/package.json")
        try make("App/node_modules/x/index.js")
        for index in 0..<2_000 { try make("App/src/file-\(index).ts") }
        try age("App", by: 30 * Self.day)
        let finder = ProjectFinder(roots: [home], excluding: [])
        let cutoff = reference.addingTimeInterval(-7 * Self.day)

        autoreleasepool {
            let before = blocksInUse()
            let found = finder.projects(cutoff: cutoff)

            XCTAssertEqual(found.count, 1)
            XCTAssertLessThan(blocksInUse() - before, 2_000)
        }
    }

    private func blocksInUse() -> Int {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return Int(statistics.blocks_in_use)
    }

    private func makeXcodeBuildFolder(_ relativePath: String, usedAgo: TimeInterval) throws {
        try make("App/App.xcodeproj/project.pbxproj")
        try make(relativePath + "/Build/Products/App.o")
        let properties: [String: Any] = [
            "WorkspacePath": home.appendingPathComponent("App/App.xcodeproj").path,
            "LastAccessedDate": reference.addingTimeInterval(-usedAgo),
        ]
        try PropertyListSerialization.data(fromPropertyList: properties, format: .xml, options: 0)
            .write(to: home.appendingPathComponent(relativePath + "/info.plist"))
    }

    func testAPythonEnvironmentNeedsItsOwnConfigFile() async throws {
        try make("Projects/tool/pyproject.toml")
        try make("Projects/tool/venv/data.txt")
        try make("Projects/tool/.venv/pyvenv.cfg")
        try age("Projects/tool", by: 30 * Self.day)

        let found = rows(await scan())
        let row = try XCTUnwrap(found.first)

        XCTAssertEqual(row.removalPaths.map(\.lastPathComponent), [".venv"])
    }

    func testNothingInsideAnArtifactIsWalkedAsAProject() async throws {
        try make("Projects/site/package.json")
        try make("Projects/site/node_modules/dep/package.json")
        try make("Projects/site/node_modules/dep/node_modules/inner/index.js")
        try age("Projects/site", by: 30 * Self.day)

        let found = rows(await scan())
        XCTAssertEqual(found.count, 1)
    }

    func testPersonalFoldersAreNotEnteredWithoutPermission() async throws {
        try make("Documents/site/package.json")
        try make("Documents/site/node_modules/x/index.js")
        try age("Documents/site", by: 30 * Self.day)

        let closed = await scan(personal: false)
        XCTAssertTrue(rows(closed).isEmpty)
        XCTAssertNotNil(closed.items.first { $0.id == "project.note.personal" })

        let open = await scan(personal: true)
        XCTAssertEqual(rows(open).count, 1)
        XCTAssertNil(open.items.first { $0.id == "project.note.personal" })
    }

    func testLibraryAndHiddenFoldersAreNotSearched() async throws {
        try make("Library/Caches/thing/package.json")
        try make("Library/Caches/thing/node_modules/x.js")
        try make(".config/tool/package.json")
        try make(".config/tool/node_modules/x.js")
        try age("Library", by: 30 * Self.day)
        try age(".config", by: 30 * Self.day)

        let found = rows(await scan())
        XCTAssertTrue(found.isEmpty)
    }
}
