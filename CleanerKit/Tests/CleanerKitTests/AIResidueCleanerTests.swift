import XCTest
@testable import CleanerKit

final class AIResidueCleanerTests: XCTestCase {
    private var root: URL!
    private var home: URL!
    private var applications: URL!
    private var binaries: URL!
    private var temporary: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("AIResidueCleanerTests-\(UUID().uuidString)")
        home = root.appendingPathComponent("home")
        applications = root.appendingPathComponent("Applications")
        binaries = root.appendingPathComponent("bin")
        temporary = root.appendingPathComponent("tmp")
        for url in [home, applications, binaries, temporary] {
            try FileManager.default.createDirectory(at: url!, withIntermediateDirectories: true)
        }
    }

    override func tearDownWithError() throws {
        if let root, let walker = FileManager.default.enumerator(atPath: root.path) {
            for case let relative as String in walker {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: root.appendingPathComponent(relative).path
                )
            }
        }
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeFile(_ relativePath: String, bytes: Int = 4_096) throws -> URL {
        let url = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func makeApplication(named name: String, bundleID: String) throws {
        let bundle = applications.appendingPathComponent("\(name).app/Contents")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["CFBundleIdentifier": bundleID], format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Info.plist"))
    }

    private func makeExecutable(_ name: String) throws {
        try Data().write(to: binaries.appendingPathComponent(name))
    }

    private func makeCleaner(
        removal: RemovalPreference = .trash,
        environment: [String: String] = [:],
        live: LiveProcesses? = .idle,
        ownRowBytes: Int64 = 500_000_000
    ) -> AIResidueCleaner {
        AIResidueCleaner(
            homeDirectory: home,
            removal: removal,
            environment: environment,
            applicationDirectories: [applications],
            executableDirectories: [binaries],
            temporaryDirectory: temporary,
            ownRowBytes: ownRowBytes,
            liveProcesses: { live }
        )
    }

    @discardableResult
    private func makeSession(
        _ sessionID: String,
        project: String = "-Users-someone",
        file: String = "scratchpad/frame.png",
        bytes: Int = 40_000,
        endedHoursAgo: Double? = 72
    ) throws -> URL {
        let session = temporary
            .appendingPathComponent("claude-\(getuid())/\(project)/\(sessionID)")
        let url = session.appendingPathComponent(file)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(repeating: 3, count: bytes).write(to: url)
        if let endedHoursAgo {
            let when = Date(timeIntervalSinceNow: -endedHoursAgo * 3_600)
            for target in [url, url.deletingLastPathComponent(), session] {
                try FileManager.default.setAttributes([.modificationDate: when], ofItemAtPath: target.path)
            }
        }
        return session
    }

    private func item(_ id: String, in items: [CleanupItem]) throws -> CleanupItem {
        try XCTUnwrap(items.first { $0.id == id }, id)
    }

    // MARK: - A model cache is not junk

    func testModelWeightsAreNeverSelectedForTheUserEvenWhenTheToolIsGone() async throws {
        try makeFile(".ollama/models/blobs/sha256-a", bytes: 40_000)

        let result = await makeCleaner().scan()
        let row = try item("ai.ollama.modelWeights", in: result.items)

        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(row.groupID, AIGroup.residue)
        XCTAssertNotNil(row.displayedWarning)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 40_000)
    }

    func testTheWeightsRowSaysSomethingElseOnceTheToolIsGone() async throws {
        try makeFile(".ollama/models/blobs/sha256-a", bytes: 40_000)

        let gone = try await item("ai.ollama.modelWeights", in: makeCleaner().scan().items)
        try makeExecutable("ollama")
        let installed = try await item("ai.ollama.modelWeights", in: makeCleaner().scan().items)

        XCTAssertEqual(installed.groupID, AIGroup.models)
        XCTAssertEqual(installed.risk, .off)
        XCTAssertNotEqual(gone.displayedWarning, installed.displayedWarning)
    }

    // MARK: - What a tool that is gone left behind

    func testACacheLeftByAToolThatIsGoneIsTheOneThingSelectedByDefault() async throws {
        try makeFile("Library/Application Support/Windsurf/Preferences")
        try makeFile("Library/Application Support/Windsurf/Cache/blob", bytes: 20_000)

        let result = await makeCleaner().scan()
        let row = try item("ai.windsurf.cache", in: result.items)

        XCTAssertEqual(row.risk, .on)
        XCTAssertEqual(row.groupID, AIGroup.residue)
    }

    func testTheSameCacheIsNotSelectedWhileTheToolIsStillInstalled() async throws {
        try makeFile("Library/Application Support/Windsurf/Preferences")
        try makeFile("Library/Application Support/Windsurf/Cache/blob", bytes: 20_000)
        try makeApplication(named: "Windsurf", bundleID: "com.exafunction.windsurf")

        let result = await makeCleaner().scan()
        let row = try item("ai.windsurf.cache", in: result.items)

        XCTAssertEqual(row.risk, .off)
        XCTAssertEqual(row.groupID, AIGroup.tooling)
    }

    func testSessionsStayLockedWhenTheToolThatWroteThemIsGone() async throws {
        try makeFile("Library/Application Support/Windsurf/Preferences")
        try makeFile("Library/Application Support/Windsurf/User/History/1/entries.json")

        let result = await makeCleaner().scan()
        let row = try item("ai.windsurf.record", in: result.items)

        XCTAssertEqual(row.risk, .locked)
        XCTAssertEqual(row.groupID, AIGroup.residue)
    }

    func testSessionsGoToTheTrashEvenWhenPermanentDeletionIsChosen() async throws {
        try makeFile(".claude/settings.json")
        try makeFile(".claude/projects/a/session.jsonl", bytes: 8_000)
        try makeFile(".claude/cache/blob", bytes: 8_000)

        let result = await makeCleaner(removal: .permanent).scan()

        XCTAssertEqual(try item("ai.claude-code.record", in: result.items).method, .trash)
        XCTAssertEqual(try item("ai.claude-code.cache", in: result.items).method, .permanent)
    }

    // MARK: - Ownership is never read off a name

    func testADirectoryThatMatchesOnlyByNameIsNamedAndNeverOffered() async throws {
        try makeFile(".claude/projects-that-are-not-ours/a.bin", bytes: 30_000)

        let result = await makeCleaner().scan()

        XCTAssertNil(result.items.first { $0.id.hasPrefix("ai.claude-code.") })
        let note = try XCTUnwrap(result.items.first { $0.id.hasPrefix("ai.unconfirmed.") })
        XCTAssertEqual(note.risk, .info)
        XCTAssertEqual(note.path?.lastPathComponent, ".claude")
    }

    func testOneMarkerInsideTheDirectoryIsWhatOpensIt() async throws {
        try makeFile(".claude/projects-that-are-not-ours/a.bin", bytes: 30_000)
        try makeFile(".claude/settings.json")
        try makeFile(".claude/cache/blob", bytes: 30_000)

        let result = await makeCleaner().scan()

        XCTAssertNotNil(result.items.first { $0.id == "ai.claude-code.cache" })
        XCTAssertNil(result.items.first { $0.id.hasPrefix("ai.unconfirmed.") })
    }

    func testReadingAMarkerIsStrongerEvidenceThanReadingAName() throws {
        let markers = AIToolHome("x", .markers(["settings.json"]), [])
        let name = AIToolHome("y", .pathIsIdentity, [])
        let directory = home.appendingPathComponent("x")
        try makeFile("x/settings.json")

        XCTAssertEqual(AIResidueCleaner.evidence(for: markers, at: directory), .certain)
        XCTAssertEqual(AIResidueCleaner.evidence(for: name, at: directory), .strong)
        XCTAssertNil(
            AIResidueCleaner.evidence(for: markers, at: home.appendingPathComponent("y"))
        )
    }

    func testARowIsOnlyAsWellEvidencedAsItsWeakestFolder() async throws {
        try makeFile(".claude/settings.json")
        try makeFile(".claude/cache/blob", bytes: 8_000)
        try makeFile(".claude/projects/a/session.jsonl", bytes: 8_000)
        try makeFile("Library/Caches/claude-cli-nodejs/project/log", bytes: 8_000)

        let result = await makeCleaner().scan()

        XCTAssertEqual(try item("ai.claude-code.cache", in: result.items).evidence, .strong)
        XCTAssertEqual(try item("ai.claude-code.record", in: result.items).evidence, .certain)
    }

    // MARK: - "Gone" has to be earned

    func testAnApplicationUnderAnotherNameStillCountsAsInstalled() async throws {
        try makeFile("Library/Application Support/Windsurf/Preferences")
        try makeFile("Library/Application Support/Windsurf/Cache/blob", bytes: 20_000)
        try makeApplication(named: "Devin", bundleID: "com.exafunction.windsurf")

        let result = await makeCleaner().scan()

        XCTAssertEqual(try item("ai.windsurf.cache", in: result.items).groupID, AIGroup.tooling)
    }

    func testNothingIsCalledMissingOnASearchThatCameBackShort() async throws {
        try makeFile("Library/Application Support/Windsurf/Preferences")
        try makeFile("Library/Application Support/Windsurf/Cache/blob", bytes: 20_000)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: applications.path
        )

        let result = await makeCleaner().scan()
        let row = try item("ai.windsurf.cache", in: result.items)

        XCTAssertEqual(row.groupID, AIGroup.tooling)
        XCTAssertEqual(row.risk, .off)
    }

    func testTheSearchRowSaysWhenItCouldNotFinishLooking() async throws {
        let complete = try await item("ai.note.residue", in: makeCleaner().scan().items)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: applications.path
        )
        let short = try await item("ai.note.residue", in: makeCleaner().scan().items)

        XCTAssertNotEqual(complete.displayedWarning, short.displayedWarning)
    }

    // MARK: - Shape

    func testOneRowPerKindRatherThanOnePerFolder() async throws {
        try makeFile(".claude/settings.json")
        for name in ["cache", "paste-cache", "image-cache", "shell-snapshots"] {
            try makeFile(".claude/\(name)/blob", bytes: 4_096)
        }

        let result = await makeCleaner().scan()
        let rows = result.items.filter { $0.id.hasPrefix("ai.claude-code.") }
        let cache = try item("ai.claude-code.cache", in: result.items)

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(cache.effectiveRemovalPaths.count, 4)
    }

    func testAFolderThatWillNotOpenCostsARowRatherThanASmallerFigure() async throws {
        try makeFile(".claude/settings.json")
        try makeFile(".claude/cache/blob", bytes: 8_000)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o000],
            ofItemAtPath: home.appendingPathComponent(".claude").path
        )

        let result = await makeCleaner().scan()

        XCTAssertFalse(result.unreadablePaths.isEmpty)
        let row = try XCTUnwrap(result.items.first { $0.id.hasPrefix("ai.permission.") })
        XCTAssertEqual(row.risk, .info)
    }

    func testTheModelRowAppearsOnlyWhileNothingWasFound() async throws {
        let empty = await makeCleaner().scan()
        try makeFile(".cache/huggingface/hub/models--x/blob", bytes: 50_000)
        try makeFile(".cache/huggingface/token")
        let found = await makeCleaner().scan()

        XCTAssertNotNil(empty.items.first { $0.id == "ai.note.models" })
        XCTAssertNil(found.items.first { $0.id == "ai.note.models" })
        XCTAssertEqual(
            try item("ai.huggingface.modelWeights", in: found.items).groupID,
            AIGroup.models
        )
    }

    func testTheAnnouncedHeadingsAreTheOnesThatCanHoldSomethingToAct() {
        XCTAssertEqual(
            makeCleaner().plannedGroupIDs,
            [AIGroup.models, AIGroup.tooling, AIGroup.records, AIGroup.residue]
        )
    }

    // MARK: - Paths on a screen that reads the other way

    func testEveryPathWrittenIntoASentenceIsOneIsolatedRun() async throws {
        try makeFile(".claude/projects-that-are-not-ours/a.bin", bytes: 8_000)

        let result = await makeCleaner().scan()
        let note = try XCTUnwrap(result.items.first { $0.id.hasPrefix("ai.unconfirmed.") })
        let search = try item("ai.note.residue", in: result.items)

        XCTAssertTrue(note.title.contains(HomeRelativePath.isolated("~/.claude")), note.title)
        let places = try XCTUnwrap(search.displayedWarning)
        XCTAssertEqual(places.filter { $0 == "\u{2068}" }.count, 1)
        XCTAssertTrue(places.contains(applications.path))
    }

    // MARK: - Where the caches were moved to

    func testAnEnvironmentVariableMovesTheCacheHomes() async throws {
        let elsewhere = root.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(
            at: elsewhere.appendingPathComponent("huggingface/hub"),
            withIntermediateDirectories: true
        )
        try Data(repeating: 3, count: 50_000)
            .write(to: elsewhere.appendingPathComponent("huggingface/hub/blob"))

        let result = await makeCleaner(environment: ["XDG_CACHE_HOME": elsewhere.path]).scan()
        let row = try item("ai.huggingface.modelWeights", in: result.items)

        XCTAssertEqual(row.path?.path, elsewhere.appendingPathComponent("huggingface").path)
    }

    func testARelativeEnvironmentValueIsIgnored() async throws {
        try makeFile(".cache/huggingface/hub/blob", bytes: 50_000)

        let result = await makeCleaner(environment: ["XDG_CACHE_HOME": "cache"]).scan()
        let row = try item("ai.huggingface.modelWeights", in: result.items)

        XCTAssertEqual(row.path?.path, home.appendingPathComponent(".cache/huggingface").path)
    }

    // MARK: - The person's own memory is not residue

    func testTheAgentsMemoryIsNotTakenByTheRowThatOffersTheTranscripts() async throws {
        try makeFile(".claude/settings.json")
        try makeFile(".claude/projects/-Users-someone/session.jsonl", bytes: 30_000)
        try makeFile(".claude/projects/-Users-someone/memory/MEMORY.md", bytes: 20_000)
        try makeExecutable("claude")

        let row = try await item("ai.claude-code.record", in: makeCleaner().scan().items)
        let memory = home.appendingPathComponent(".claude/projects/-Users-someone/memory")
        let transcript = home.appendingPathComponent(".claude/projects/-Users-someone/session.jsonl")

        XCTAssertFalse(
            row.removalPaths.contains { covers($0, memory) },
            "removing this row would take the memory with it: \(row.removalPaths.map(\.path))"
        )
        XCTAssertTrue(
            row.removalPaths.contains { covers($0, transcript) },
            "the transcripts beside it stopped being offered: \(row.removalPaths.map(\.path))"
        )
    }

    func testTheMemoryBytesAreNotCountedAsSpaceTheRecordsRowWouldFree() async throws {
        try makeFile(".claude/settings.json")
        try makeFile(".claude/projects/-Users-someone/session.jsonl", bytes: 30_000)
        try makeFile(".claude/projects/-Users-someone/memory/MEMORY.md", bytes: 500_000)
        try makeExecutable("claude")

        let row = try await item("ai.claude-code.record", in: makeCleaner().scan().items)

        XCTAssertLessThan(try XCTUnwrap(row.reclaimableBytes), 500_000)
    }

    private func covers(_ offered: URL, _ target: URL) -> Bool {
        let offeredPath = offered.resolvingSymlinksInPath().path
        let targetPath = target.resolvingSymlinksInPath().path
        return targetPath == offeredPath || targetPath.hasPrefix(offeredPath + "/")
    }

    // MARK: - What an agent leaves in its scratch space

    func testAFinishedSessionsScratchSpaceIsOffered() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let session = try makeSession("11111111-1111-1111-1111-111111111111")

        let row = try await item("ai.claude-code.workspace", in: makeCleaner().scan().items)

        XCTAssertTrue(row.removalPaths.contains { covers($0, session) })
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(row.reclaimableBytes), 40_000)
    }

    func testASessionStillBeingWrittenIsNotOffered() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let live = try makeSession("22222222-2222-2222-2222-222222222222", endedHoursAgo: nil)
        try makeSession("33333333-3333-3333-3333-333333333333")

        let row = try await item("ai.claude-code.workspace", in: makeCleaner().scan().items)

        XCTAssertFalse(
            row.removalPaths.contains { covers($0, live) },
            "the live session was offered: \(row.removalPaths.map(\.path))"
        )
    }

    private func open(_ identifiers: String..., startedHoursAgo: Double = 90) -> LiveProcesses {
        LiveProcesses(executables: [], sessions: identifiers.map {
            .init(agent: .claudeCode, startedAt: Date(timeIntervalSinceNow: -startedHoursAgo * 3_600), identifier: $0)
        })
    }

    func testAnOpenSessionIsNotOfferedHoweverLongItHasBeenQuiet() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let quiet = "77777777-7777-7777-7777-777777777777"
        let quietAndNumbered = "03f4d359-66ed-4f30-a5f0-d5a46cf41245"
        let folders = [
            try makeSession(quiet),
            try makeSession("791022337984", project: "s"),
        ]
        let finished = [
            try makeSession("88888888-8888-8888-8888-888888888888", endedHoursAgo: 2),
            try makeSession("001297144505", project: "s", endedHoursAgo: 2),
        ]

        let row = try await item(
            "ai.claude-code.workspace",
            in: makeCleaner(live: open(quiet, quietAndNumbered)).scan().items
        )

        for folder in folders {
            XCTAssertFalse(row.removalPaths.contains { covers($0, folder) }, "\(folder.path) belongs to an open session")
        }
        for folder in finished {
            XCTAssertTrue(row.removalPaths.contains { covers($0, folder) }, "\(folder.path) belongs to one that is over")
        }
        XCTAssertEqual(row.risk, .off)
    }

    func testASessionThatCannotBeShownToBeOverIsOfferedOnlyAfterADay() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let old = try makeSession("99999999-9999-9999-9999-999999999999", endedHoursAgo: 30)
        let recent = try makeSession("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", endedHoursAgo: 2)
        let recentNumbered = try makeSession("001297144505", project: "s", endedHoursAgo: 2)

        let unreadable = try await item("ai.claude-code.workspace", in: makeCleaner(live: nil).scan().items)
        XCTAssertTrue(unreadable.removalPaths.contains { covers($0, old) })
        XCTAssertFalse(unreadable.removalPaths.contains { covers($0, recent) || covers($0, recentNumbered) })

        let readable = try await item("ai.claude-code.workspace", in: makeCleaner().scan().items)
        XCTAssertTrue(readable.removalPaths.contains { covers($0, recent) })
        XCTAssertFalse(readable.removalPaths.contains { covers($0, recentNumbered) })
    }

    func testAFolderSomethingMayStillUseIsNotOffered() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let before = try makeSession("bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", endedHoursAgo: 12)
        let since = try makeSession("cccccccc-cccc-cccc-cccc-cccccccccccc", endedHoursAgo: 4)
        let worked = try makeSession("dddddddd-dddd-dddd-dddd-dddddddddddd", endedHoursAgo: 12)
        let live = LiveProcesses(
            executables: [],
            sessions: [.init(agent: .claudeCode, startedAt: Date(timeIntervalSinceNow: -6 * 3_600))],
            workingDirectories: [PathIdentity.canonical(worked.appendingPathComponent("scratchpad"))]
        )

        let row = try await item("ai.claude-code.workspace", in: makeCleaner(live: live).scan().items)

        XCTAssertTrue(row.removalPaths.contains { covers($0, before) })
        XCTAssertFalse(row.removalPaths.contains { covers($0, since) || covers($0, worked) })
    }

    func testAProjectWhoseSessionsHoldMuchIsARowOfItsOwn() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let spelling = String(home.path.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        let numbered = "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee"
        try makeFile(".claude/projects/\(spelling)-Documents-sketch-book/\(numbered).jsonl")
        let film = [
            try makeSession("ffffffff-ffff-ffff-ffff-ffffffffffff", project: "\(spelling)-Documents-sketch-book", bytes: 300_000),
            try makeSession(SessionOffer.number(of: numbered), project: "s", bytes: 300_000),
        ]
        let small = try makeSession("12121212-1212-1212-1212-121212121212", project: "\(spelling)-Documents-sketch-pad")

        let items = try await makeCleaner(ownRowBytes: 500_000).scan().items

        let own = try item("ai.claude-code.workspace.sketch-book", in: items)
        XCTAssertEqual(own.title, L("ai.row.workspace.project", "Claude Code", "sketch-book"))
        XCTAssertEqual(own.removalPaths.count, 2)
        for folder in film { XCTAssertTrue(own.removalPaths.contains { covers($0, folder) }) }
        let rest = try item("ai.claude-code.workspace", in: items)
        XCTAssertEqual(rest.removalPaths.count, 1)
        XCTAssertTrue(rest.removalPaths.contains { covers($0, small) })
    }

    func testAProjectIsCalledByItsFolder() {
        let home = URL(fileURLWithPath: "/Users/some.one")
        XCTAssertEqual(ProjectSpelling.title("-Users-some-one-Documents-sketch-book", home: home), "sketch-book")
        XCTAssertEqual(ProjectSpelling.title("-Users-some-one-Documents", home: home), "Documents")
        XCTAssertEqual(ProjectSpelling.title("-Users-some-one-code", home: home), "code")
        XCTAssertNil(ProjectSpelling.title("-private-tmp-claude-501-x", home: home))
        XCTAssertNil(ProjectSpelling.title("-Users-some-one", home: home))
    }

    func testASessionOpenedAgainBeforeTheRemovalKeepsItsFiles() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let reopened = "13131313-1313-1313-1313-131313131313"
        let folders = [try makeSession(reopened), try makeSession("14141414-1414-1414-1414-141414141414")]
        let row = try await item("ai.claude-code.workspace", in: makeCleaner(removal: .permanent).scan().items)
        XCTAssertEqual(row.removalPaths.count, 2)
        let live = open(reopened)

        let runner = RemovalRunner(
            log: RemovalLog(directory: temporary.appendingPathComponent("log")), liveProcesses: { live }
        )
        let result = runner.run(plan: RemovalPlanner.plan(
            items: [row], selectedIDs: [row.id], volumeURL: home, using: .permanent
        ))

        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folders[0].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folders[1].path))
    }

    func testTheScratchRootItselfIsNeverOffered() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let first = try makeSession("44444444-4444-4444-4444-444444444444")
        let second = try makeSession("55555555-5555-5555-5555-555555555555", project: "-Users-elsewhere")
        let root = temporary.appendingPathComponent("claude-\(getuid())")

        let row = try await item("ai.claude-code.workspace", in: makeCleaner().scan().items)

        XCTAssertFalse(
            row.removalPaths.contains { covers($0, root) },
            "the scratch root was offered: \(row.removalPaths.map(\.path))"
        )
        XCTAssertTrue(row.removalPaths.contains { covers($0, first) })
        XCTAssertTrue(row.removalPaths.contains { covers($0, second) })
    }

    func testADirectoryAtSessionDepthWithAnotherKindOfNameIsNotOfferedAsASession() async throws {
        try makeFile(".claude/settings.json")
        try makeExecutable("claude")
        let session = try makeSession("66666666-6666-6666-6666-666666666666")
        let notASession = try makeSession(
            "2087072465332395599-10154125590812152235-2c647e61831664b9",
            project: "bash-edit-diff",
            file: "edit.diff"
        )

        let row = try await item("ai.claude-code.workspace", in: makeCleaner().scan().items)

        XCTAssertFalse(
            row.removalPaths.contains { covers($0, notASession) },
            "a working directory was offered as a session: \(row.removalPaths.map(\.path))"
        )
        XCTAssertTrue(row.removalPaths.contains { covers($0, session) })
    }

    // MARK: - Installed versions

    func testTheNewestVersionIsNeverOffered() async throws {
        try makeExecutable("claude")
        try makeFile(".local/share/claude/versions/2.1.9")
        try makeFile(".local/share/claude/versions/2.1.10")

        let result = await makeCleaner().scan()
        let row = try item("ai.claude-code.payload", in: result.items)

        XCTAssertEqual(row.removalPaths.map(\.lastPathComponent), ["2.1.9"])
    }

    func testTheVersionTheLauncherPointsAtIsKeptEvenWhenOlder() async throws {
        try makeExecutable("claude")
        let pinned = try makeFile(".local/share/claude/versions/2.1.9")
        try makeFile(".local/share/claude/versions/2.1.10")
        try makeFile(".local/share/claude/versions/2.1.11")
        let launcher = home.appendingPathComponent(".local/bin/claude")
        try FileManager.default.createDirectory(
            at: launcher.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: launcher, withDestinationURL: pinned)

        let result = await makeCleaner().scan()
        let row = try item("ai.claude-code.payload", in: result.items)

        XCTAssertEqual(row.removalPaths.map(\.lastPathComponent), ["2.1.10"])
    }

    func testASingleVersionOffersNothing() async throws {
        try makeExecutable("claude")
        try makeFile(".local/share/claude/versions/2.1.10")

        let result = await makeCleaner().scan()

        XCTAssertNil(result.items.first { $0.id == "ai.claude-code.payload" })
    }

    func testAVersionAProcessIsRunningFromIsKept() async throws {
        try makeExecutable("claude")
        let running = try makeFile(".local/share/claude/versions/2.1.9")
        try makeFile(".local/share/claude/versions/2.1.10")
        try makeFile(".local/share/claude/versions/2.1.11")
        let live = LiveProcesses(executables: [PathIdentity.canonical(running)], sessions: [])

        let result = await makeCleaner(live: live).scan()
        let row = try item("ai.claude-code.payload", in: result.items)

        XCTAssertEqual(row.removalPaths.map(\.lastPathComponent), ["2.1.10"])
    }

    func testNoVersionIsOfferedWhenRunningProcessesAreUnknown() async throws {
        try makeExecutable("claude")
        try makeFile(".local/share/claude/versions/2.1.9")
        try makeFile(".local/share/claude/versions/2.1.10")

        let result = await makeCleaner(live: nil).scan()

        XCTAssertNil(result.items.first { $0.id == "ai.claude-code.payload" })
    }

    // MARK: - Shell snapshots

    func testShellSnapshotsOfRunningSessionsAreKept() async throws {
        try makeFile(".claude/settings.json")
        let old = try makeFile(".claude/shell-snapshots/snapshot-zsh-old.sh")
        let current = try makeFile(".claude/shell-snapshots/snapshot-zsh-current.sh")
        let sessionStart = Date().addingTimeInterval(-3_600)
        try FileManager.default.setAttributes([.creationDate: sessionStart.addingTimeInterval(-86_400)], ofItemAtPath: old.path)
        try FileManager.default.setAttributes([.creationDate: sessionStart.addingTimeInterval(5)], ofItemAtPath: current.path)
        let live = LiveProcesses(executables: [], sessions: [.init(agent: .claudeCode, startedAt: sessionStart)])

        let result = await makeCleaner(live: live).scan()
        let paths = try item("ai.claude-code.cache", in: result.items).removalPaths.map(\.lastPathComponent)

        XCTAssertTrue(paths.contains("snapshot-zsh-old.sh"))
        XCTAssertFalse(paths.contains("snapshot-zsh-current.sh"))
        XCTAssertFalse(paths.contains("shell-snapshots"))
    }

    func testShellSnapshotsAreOfferedFileByFileWithNoSessionRunning() async throws {
        try makeFile(".claude/settings.json")
        let old = try makeFile(".claude/shell-snapshots/snapshot-zsh-a.sh")
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-60)], ofItemAtPath: old.path)

        let result = await makeCleaner().scan()
        let paths = try item("ai.claude-code.cache", in: result.items).removalPaths.map(\.lastPathComponent)

        XCTAssertEqual(paths, ["snapshot-zsh-a.sh"])
    }

    func testSkillsAndPluginsAreNotOfferedAsProgramFiles() async throws {
        try makeExecutable("claude")
        try makeFile(".claude/settings.json")
        try makeFile(".claude/skills/review/SKILL.md")
        try makeFile(".claude/plugins/config.json")
        try makeFile(".local/share/claude/versions/2.1.9")
        try makeFile(".local/share/claude/versions/2.1.10")

        let result = await makeCleaner().scan()
        let payload = try item("ai.claude-code.payload", in: result.items)

        XCTAssertEqual(payload.removalPaths.map(\.lastPathComponent), ["2.1.9"])
        XCTAssertEqual(try item("ai.claude-code.record", in: result.items).risk, .locked)
    }

    func testTheDesktopAppsBundledClaudeCodeKeepsTheRunningVersion() async throws {
        try makeFile("Library/Application Support/Claude/Preferences")
        let running = try makeFile("Library/Application Support/Claude/claude-code/2.1.200/claude.app/Contents/MacOS/claude")
        try makeFile("Library/Application Support/Claude/claude-code/2.1.201/claude.app/Contents/MacOS/claude")
        try makeFile("Library/Application Support/Claude/claude-code/2.1.202/claude.app/Contents/MacOS/claude")
        let live = LiveProcesses(executables: [PathIdentity.canonical(running)], sessions: [])

        let result = await makeCleaner(live: live).scan()
        let paths = result.items.filter { $0.id.hasPrefix("ai.claude-desktop.") }.flatMap(\.removalPaths).map(\.lastPathComponent)

        XCTAssertEqual(paths, ["2.1.201"])
    }

    func testNoCopilotVersionIsOfferedWhileASessionRuns() async throws {
        try makeExecutable("copilot")
        try makeFile(".copilot/pkg/universal/1.0.1/index.js")
        try makeFile(".copilot/pkg/universal/1.0.2/index.js")
        let live = LiveProcesses(executables: [], sessions: [.init(agent: .copilot, startedAt: Date())])

        let idle = await makeCleaner().scan()
        let busy = await makeCleaner(live: live).scan()

        XCTAssertNotNil(idle.items.first { $0.id == "ai.copilot-cli.payload" })
        XCTAssertNil(busy.items.first { $0.id == "ai.copilot-cli.payload" })
    }

    func testNoShellSnapshotIsOfferedWhenRunningProcessesAreUnknown() async throws {
        try makeFile(".claude/settings.json")
        try makeFile(".claude/shell-snapshots/snapshot-zsh-a.sh")

        let result = await makeCleaner(live: nil).scan()

        XCTAssertNil(result.items.first { $0.id == "ai.claude-code.cache" })
    }

    // MARK: - Browser profiles

    func testAnAgentBrowserProfileOffersItsCachesAndKeepsItsSignIns() async throws {
        try makeFile(".cache/chrome-devtools-mcp/chrome-profile/Default/Cache/blob", bytes: 20_000)
        try makeFile(".cache/chrome-devtools-mcp/chrome-profile/Default/Login Data")

        let result = await makeCleaner().scan()
        let row = try item("ai.mcp-servers.cache", in: result.items)

        XCTAssertTrue(row.removalPaths.contains { $0.lastPathComponent == "Cache" })
        XCTAssertFalse(row.removalPaths.contains { $0.path.contains("Login Data") })
        XCTAssertTrue(
            AIResidueCatalogue.claimedPaths(homeDirectory: home, environment: [:])
                .contains(home.appendingPathComponent(".cache/chrome-devtools-mcp"))
        )
    }
}
