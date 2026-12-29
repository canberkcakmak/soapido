import CleanerKit
import XCTest
@testable import SoapidoApp

final class CleanerStoreTests: XCTestCase {
    @MainActor
    func testStatusTextIsPresentOnlyWhileScanning() async {
        let cleaner = GatedCleaner()
        let store = CleanerStore(cleaner: cleaner)

        XCTAssertFalse(store.isScanning)
        XCTAssertNil(store.statusText)

        let refresh = Task { await store.refresh() }
        await cleaner.waitUntilScanStarted()

        XCTAssertTrue(store.isScanning)
        XCTAssertNotNil(store.statusText)

        await cleaner.finishScan()
        await refresh.value

        XCTAssertFalse(store.isScanning)
        XCTAssertNil(store.statusText)
    }

    @MainActor
    func testASecondRefreshJoinsTheScanAlreadyInFlight() async {
        let cleaner = GatedCleaner()
        let store = CleanerStore(cleaner: cleaner)

        let first = Task { await store.refresh() }
        await cleaner.waitUntilScanStarted()
        let joiner = Task { await store.refresh() }
        await cleaner.finishScan()
        await first.value
        await joiner.value

        let scans = await cleaner.scanCount
        XCTAssertEqual(scans, 1)
    }

    @MainActor
    func testARescanUnderNewRulesDoesNotJoinTheScanBuiltUnderTheOldOnes() async {
        let cleaner = GatedCleaner()
        let store = CleanerStore(cleaner: cleaner)

        let first = Task { await store.refresh() }
        await cleaner.waitUntilScanStarted()
        let underNewRules = Task { await store.rescanUnderNewRules() }
        await cleaner.finishScan()
        await first.value

        await waitUntil { await cleaner.scanCount == 2 }
        await cleaner.finishScan()
        await underNewRules.value
    }

    @MainActor
    func testPlanningLeavesTheStoreInReviewWithoutRunningAnything() async throws {
        let runner = StubRemovalRunner()
        let store = CleanerStore(cleaners: [StaticCleaner(items: [Self.removableItem])], runner: runner)
        await store.refresh()

        store.planCleanup(for: try XCTUnwrap(store.modules.first))

        guard case .review(let plan) = store.cleanupPhase else {
            return XCTFail("beklenen .review, gelen \(store.cleanupPhase)")
        }
        XCTAssertEqual(plan.executable.map(\.itemID), ["removable"])
        XCTAssertEqual(runner.runCount, 0)
        XCTAssertTrue(store.isCleanupPresented)
        XCTAssertFalse(store.isCleaning)
    }

    @MainActor
    func testConfirmingRunsThePlanAndEndsInTheFinishedPhase() async throws {
        let runner = StubRemovalRunner()
        let store = CleanerStore(cleaners: [StaticCleaner(items: [Self.removableItem])], runner: runner)
        await store.refresh()
        store.planCleanup(for: try XCTUnwrap(store.modules.first))

        await store.confirmCleanup()

        guard case .finished = store.cleanupPhase else {
            return XCTFail("beklenen .finished, gelen \(store.cleanupPhase)")
        }
        XCTAssertEqual(runner.runCount, 1)
        XCTAssertEqual(runner.plannedItemIDs, ["removable"])
    }

    @MainActor
    func testARemovalIsReadAgainAsItEndsWhileClosingAReviewIsNot() async throws {
        let cleaner = StaticCleaner(items: [Self.removableItem])
        let store = CleanerStore(cleaners: [cleaner], runner: StubRemovalRunner(removedPaths: ["/tmp/a"]))
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        store.planCleanup(for: module)
        store.closeCleanup()
        await Task.yield()
        let afterReview = await cleaner.scanCount

        store.planCleanup(for: module)
        await store.confirmCleanup()
        await waitUntil { await cleaner.scanCount > afterReview }
        guard case .finished = store.cleanupPhase else {
            return XCTFail("expected the result to stay open, got \(store.cleanupPhase)")
        }

        XCTAssertEqual(afterReview, 1, "closing the plan must not start a scan")
        let afterRemoval = await cleaner.scanCount
        XCTAssertEqual(afterRemoval, 2)
    }

    @MainActor
    func testRefreshIsRefusedWhileARunIsInFlight() async throws {
        let cleaner = StaticCleaner(items: [Self.removableItem])
        let runner = StubRemovalRunner(blocks: true)
        let store = CleanerStore(cleaners: [cleaner], runner: runner)
        await store.refresh()
        store.planCleanup(for: try XCTUnwrap(store.modules.first))

        let run = Task { await store.confirmCleanup() }
        await waitUntil { store.isCleaning }
        await store.refresh()
        let duringRun = await cleaner.scanCount
        runner.release()
        await run.value

        XCTAssertEqual(duringRun, 1)
        XCTAssertFalse(store.isScanning)
    }

    @MainActor
    func testAReadThatComesDuringACleanupWaitsForIt() async throws {
        let cache = StaticCleaner(id: "cache", items: [Self.removableItem])
        let large = StaticCleaner(id: "large", items: [Self.item(id: "big")])
        let runner = StubRemovalRunner(blocks: true)
        let store = CleanerStore(cleaners: [cache, large], runner: runner)
        await store.refresh()
        store.planCleanup(for: try XCTUnwrap(store.modules.first))

        let run = Task { await store.confirmCleanup() }
        await waitUntil { store.isCleaning }
        let readsBefore = await large.scanCount
        await store.remeasure("large")
        XCTAssertEqual(store.activity(of: [store.modules[1]]), .queued)
        runner.release()
        await run.value
        await waitUntil { await large.scanCount == readsBefore + 1 }
        await waitUntil { store.modules[1].state == .ready }
    }

    @MainActor
    func testNoScanMayBeStartedWhileARemovalIsRunning() async throws {
        let runner = StubRemovalRunner(blocks: true)
        let store = CleanerStore(cleaners: [StaticCleaner(items: [Self.removableItem])], runner: runner)
        await store.refresh()
        XCTAssertTrue(store.canStartScan)
        store.planCleanup(for: try XCTUnwrap(store.modules.first))

        let run = Task { await store.confirmCleanup() }
        await waitUntil { store.isCleaning }
        let duringRun = store.canStartScan
        runner.release()
        await run.value

        XCTAssertFalse(duringRun)
        XCTAssertTrue(store.canStartScan)
    }

    @MainActor
    func testTheStatusBeforeTheFirstScanIsNeitherScanningNorComplete() async {
        let cleaner = GatedCleaner()
        let store = CleanerStore(cleaner: cleaner)

        XCTAssertEqual(store.scanStatus, .notScannedYet)

        let refresh = Task { await store.refresh() }
        await cleaner.waitUntilScanStarted()
        XCTAssertEqual(store.scanStatus, .scanning)

        await cleaner.finishScan()
        await refresh.value
        XCTAssertEqual(store.scanStatus, .complete)
    }

    // MARK: - A scan becoming known

    @MainActor
    func testEveryCategoryTheScanWillReportIsAlreadyARowBeforeAnyModuleLands() async {
        let caches = GatedCleaner(
            id: "cache",
            plannedGroupIDs: [CacheGroup.xcode, CacheGroup.simulator]
        )
        let junk = GatedCleaner(id: "user-junk", plannedGroupIDs: [JunkGroup.trash])
        let store = CleanerStore(cleaners: [caches, junk])

        let refresh = Task { await store.refresh() }
        await caches.waitUntilScanStarted()
        let entries = store.categoryEntries(inDimension: .disk)

        XCTAssertEqual(entries.map(\.id), [CacheGroup.xcode, CacheGroup.simulator, JunkGroup.trash])
        XCTAssertTrue(entries.allSatisfy { entry in
            guard case .pending = entry else { return false }
            return true
        })

        await caches.finishScan()
        await junk.waitUntilScanStarted()
        await junk.finishScan()
        await refresh.value
    }

    @MainActor
    func testAModuleThatLandedShowsItsFiguresWhileTheNextIsStillPending() async throws {
        let caches = GatedCleaner(
            id: "cache",
            items: [Self.item(id: "derived", groupID: CacheGroup.xcode)],
            plannedGroupIDs: [CacheGroup.xcode, CacheGroup.simulator]
        )
        let junk = GatedCleaner(id: "user-junk", plannedGroupIDs: [JunkGroup.trash])
        let store = CleanerStore(cleaners: [caches, junk])

        let refresh = Task { await store.refresh() }
        await caches.waitUntilScanStarted()
        await junk.waitUntilScanStarted()
        await caches.finishScan()
        await waitUntil { store.modules.first?.state == .ready }
        let entries = store.categoryEntries(inDimension: .disk)

        XCTAssertEqual(entries.map(\.id), [CacheGroup.xcode, JunkGroup.trash])
        guard case .measured(let measured) = try XCTUnwrap(entries.first) else {
            return XCTFail("landed module still pending")
        }
        XCTAssertEqual(measured.items.count, 1)
        XCTAssertEqual(measured.moduleID, "cache")
        guard case .pending = try XCTUnwrap(entries.dropFirst().first) else {
            return XCTFail("module still scanning is not pending")
        }

        await junk.finishScan()
        await refresh.value
    }

    @MainActor
    func testTheScanNamesTheFirstModuleItIsInside() async throws {
        let first = GatedCleaner(id: "cache")
        let second = GatedCleaner(id: "user-junk")
        let store = CleanerStore(cleaners: [first, second])

        let refresh = Task { await store.refresh() }
        await first.waitUntilScanStarted()
        await second.waitUntilScanStarted()
        XCTAssertEqual(store.measuringModuleID, "cache")

        await first.finishScan()
        await waitUntil { store.modules.first?.state == .ready }
        XCTAssertEqual(store.measuringModuleID, "user-junk")

        await second.finishScan()
        await refresh.value
        XCTAssertNil(store.measuringModuleID)
    }

    @MainActor
    func testAModuleReadAgainDuringAScanIsNotOverwrittenByTheScan() async throws {
        let busy = ["cache", "user-junk", "ai-residue"].map { GatedCleaner(id: $0) }
        XCTAssertEqual(busy.count, CleanerStore.scanLanes)
        let queued = StaticCleaner(id: "uninstaller", items: [Self.item(id: "chosen")])
        let store = CleanerStore(cleaners: busy + [queued])

        let refresh = Task { await store.refresh() }
        for cleaner in busy { await cleaner.waitUntilScanStarted() }
        await store.remeasure("uninstaller")

        XCTAssertEqual(store.modules[3].state, .ready, "answered before the scan got there")

        for cleaner in busy { await cleaner.finishScan() }
        await refresh.value

        let count = await queued.scanCount
        XCTAssertEqual(count, 1, "the scan kept the fresher reading instead of walking again")
        XCTAssertEqual(store.modules[3].items.map(\.id), ["chosen"])
    }

    @MainActor
    func testTheScanWalksSeveralModulesAtOnce() async {
        let cleaners = ["cache", "user-junk", "ai-residue", "docker"].map { GatedCleaner(id: $0) }
        let store = CleanerStore(cleaners: cleaners)

        let refresh = Task { await store.refresh() }
        for cleaner in cleaners.prefix(CleanerStore.scanLanes) { await cleaner.waitUntilScanStarted() }

        XCTAssertEqual(store.measuringModuleIDs, ["cache", "user-junk", "ai-residue"])
        XCTAssertEqual(store.measuringModuleID, "cache", "the first in list order names the scan")
        let fourthStarted = await cleaners[3].scanCount
        XCTAssertEqual(fourthStarted, 0, "a fourth waits for a free lane")

        await cleaners[0].finishScan()
        await cleaners[3].waitUntilScanStarted()
        for cleaner in cleaners.dropFirst() { await cleaner.finishScan() }
        await refresh.value

        XCTAssertTrue(store.measuringModuleIDs.isEmpty)
        XCTAssertTrue(store.modules.allSatisfy { $0.state == .ready })
    }

    @MainActor
    func testWaitingForAReadingReturnsOnlyOnceTheOneInFlightHasLanded() async {
        let gated = GatedCleaner(id: "uninstaller", items: [Self.item(id: "bundle")])
        let store = CleanerStore(cleaners: [gated])
        let returned = Flag()

        let observer = Task { await store.remeasure("uninstaller") }
        await gated.waitUntilScanStarted()
        let waiting = Task { @MainActor in
            await store.remeasureAndWait("uninstaller")
            returned.isSet = true
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(returned.isSet, "returned while the reading was still in flight")

        await gated.finishScan()
        await gated.waitUntilScanStarted()
        XCTAssertFalse(returned.isSet)
        await gated.finishScan()
        await waiting.value
        await observer.value

        XCTAssertTrue(returned.isSet)
        XCTAssertEqual(store.modules.first?.state, .ready)
        XCTAssertEqual(store.modules.first?.items.map(\.id), ["bundle"])
    }

    @MainActor
    func testALandedModuleCanBePlannedWhileTheScanWalksAnother() async throws {
        let first = StaticCleaner(id: "cache", items: [Self.removableItem])
        let second = GatedCleaner(id: "user-junk")
        let store = CleanerStore(cleaners: [first, second])

        let refresh = Task { await store.refresh() }
        await second.waitUntilScanStarted()
        await waitUntil { store.modules.first?.state == .ready }
        store.planCleanup(for: try XCTUnwrap(store.modules.first))

        guard case .review = store.cleanupPhase else {
            return XCTFail("expected a plan to review, got \(store.cleanupPhase)")
        }
        store.closeCleanup()
        await second.finishScan()
        await refresh.value
    }

    @MainActor
    func testTheUninstallersRowsAreInNoneOfTheDimensionsFigures() async {
        let blocked = CleanupItem(
            id: "uninstall.bundle",
            groupID: "uninstall.group.application",
            title: "bundle",
            path: URL(fileURLWithPath: "/tmp/soapido-store/Notes.app"),
            dimension: .disk,
            logicalBytes: 500,
            reclaimableBytes: 500,
            evidence: .certain,
            risk: .on,
            method: .finderTrash,
            reversibility: .trash,
            warning: nil,
            preconditions: [Precondition(statement: "Notes must be closed", isSatisfied: false)]
        )
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache"),
            StaticCleaner(id: "uninstaller", items: [blocked]),
        ])
        await store.refresh()

        XCTAssertEqual(store.unavailableBytes(inDimension: .disk).bytes, 0)
        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 0)
        XCTAssertEqual(store.unselectedBytes(inDimension: .disk).bytes, 0)
    }

    @MainActor
    func testRemovingAPathAnotherModuleListsReadsThatModuleAgain() {
        let path = URL(fileURLWithPath: "/tmp/soapido-store/Caches/com.example.notes")
        func row(_ id: String, at url: URL) -> CleanupItem {
            CleanupItem(
                id: id,
                groupID: "group",
                title: id,
                path: url,
                dimension: .disk,
                logicalBytes: 1,
                reclaimableBytes: 1,
                evidence: .certain,
                risk: .on,
                method: .trash,
                reversibility: .trash,
                warning: nil,
                preconditions: []
            )
        }
        func module(_ id: String, _ items: [CleanupItem]) -> CleanerStore.Module {
            var module = CleanerStore.Module(id: id, title: id, symbolName: "folder", dimension: .disk)
            module.items = items
            module.state = .ready
            return module
        }
        let modules = [
            module("cache", [row("cache.caches.notes", at: path)]),
            module("uninstaller", [row("uninstall.cache.notes", at: path)]),
            module("docker", [row("docker.image", at: URL(fileURLWithPath: "/tmp/soapido-store/other"))]),
        ]
        let result = RemovalRunResult(
            items: [RemovalItemResult(
                itemID: "uninstall.cache.notes",
                title: "notes",
                action: .trash,
                attempts: [RemovalAttempt(
                    path: path,
                    outcome: .removed(record: StubRemovalRunner.record(path: path.path), logFailure: nil)
                )]
            )],
            gains: [],
            finishedAt: Date()
        )

        XCTAssertEqual(CleanerStore.modulesTouched(by: result, in: modules), ["cache", "uninstaller"])
    }

    @MainActor
    func testEveryModuleARemovalTouchedIsReadAtOnceNotInTurn() async throws {
        let path = "/tmp/soapido-store/Caches/com.example.notes"
        func row(_ id: String) -> CleanupItem {
            CleanupItem(
                id: id,
                groupID: "group",
                title: id,
                path: URL(fileURLWithPath: path),
                dimension: .disk,
                logicalBytes: 1,
                reclaimableBytes: 1,
                evidence: .certain,
                risk: .on,
                method: .trash,
                reversibility: .trash,
                warning: nil,
                preconditions: []
            )
        }
        let caches = GatedCleaner(id: "cache", items: [row("cache.notes")])
        let uninstaller = StaticCleaner(id: "uninstaller", items: [row("uninstall.notes")])
        let store = CleanerStore(
            cleaners: [caches, uninstaller],
            runner: StubRemovalRunner(removedPaths: [path])
        )
        let refresh = Task { await store.refresh() }
        await caches.waitUntilScanStarted()
        await caches.finishScan()
        await refresh.value

        store.planCleanup(of: store.modules[1].items)
        await store.confirmCleanup()
        store.closeCleanup()
        await caches.waitUntilScanStarted()
        await waitUntil { await uninstaller.scanCount == 2 }
        await waitUntil { store.modules[1].state == .ready }

        XCTAssertEqual(store.modules[0].state, .scanning, "the Caches walk is still held")
        await caches.finishScan()
    }

    @MainActor
    func testAModuleAskedForBeforeAnyScanGetsItsRowAndItsReading() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache"),
            StaticCleaner(id: "uninstaller", items: [Self.item(id: "chosen")]),
            StaticCleaner(id: "docker"),
        ])

        await store.remeasure("uninstaller")

        XCTAssertEqual(store.modules.map(\.id), ["uninstaller"])
        XCTAssertEqual(store.modules.first?.state, .ready)
        XCTAssertEqual(store.modules.first?.items.map(\.id), ["chosen"])
        XCTAssertFalse(store.hasScanned)
    }

    @MainActor
    func testNoCategoryIsListedBeforeTheFirstScan() {
        let store = CleanerStore(cleaners: [
            GatedCleaner(id: "cache", plannedGroupIDs: [CacheGroup.xcode]),
        ])

        XCTAssertEqual(store.categoryEntries(inDimension: .disk).count, 0)
    }

    // MARK: - The locked tier

    @MainActor
    func testALockedRowCannotBeTickedBeforeItsOwnGateIsOpen() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "backup", risk: .locked),
        ])])
        await store.refresh()
        let backup = try XCTUnwrap(store.modules.first?.items.first)

        XCTAssertFalse(store.canSelect(backup))
        store.toggle(backup)
        XCTAssertFalse(store.isSelected(backup))

        store.unlock(backup)

        XCTAssertTrue(store.canSelect(backup))
        store.toggle(backup)
        XCTAssertTrue(store.isSelected(backup))
        store.toggle(backup)
        XCTAssertFalse(store.isSelected(backup))
    }

    @MainActor
    func testSelectAllLeavesLockedRowsWhereTheyAre() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "cache", risk: .off),
            Self.item(id: "backup", risk: .locked),
        ])])
        await store.refresh()
        let group = try XCTUnwrap(store.groups(inDimension: .disk).first)

        store.setSelection(true, for: group.items)

        XCTAssertTrue(store.isSelected(try XCTUnwrap(group.items.first { $0.id == "cache" })))
        XCTAssertFalse(store.isSelected(try XCTUnwrap(group.items.first { $0.id == "backup" })))
    }

    @MainActor
    func testSelectAllTakesALockedRowTheUserAlreadyOpened() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "backup", risk: .locked),
        ])])
        await store.refresh()
        let group = try XCTUnwrap(store.groups(inDimension: .disk).first)
        let backup = try XCTUnwrap(group.items.first)
        store.unlock(backup)

        store.setSelection(true, for: group.items)
        XCTAssertTrue(store.isSelected(backup))

        store.setSelection(false, for: group.items)
        XCTAssertFalse(store.isSelected(backup))
    }

    @MainActor
    func testARescanClosesEveryLockOpenedBeforeIt() async throws {
        let cleaner = StaticCleaner(items: [Self.item(id: "backup", risk: .locked)])
        let store = CleanerStore(cleaners: [cleaner])
        await store.refresh()
        let backup = try XCTUnwrap(store.modules.first?.items.first)
        store.unlock(backup)
        store.toggle(backup)

        await store.refresh()

        XCTAssertFalse(store.isUnlocked(backup))
        XCTAssertFalse(store.isSelected(backup))
    }

    @MainActor
    func testALockedRowIsNeverSelectedByTheScanItself() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "backup", risk: .locked),
        ])])

        await store.refresh()

        XCTAssertTrue(store.selectedItemIDs.isEmpty)
        XCTAssertTrue(store.unlockedItemIDs.isEmpty)
    }

    // MARK: - Module states

    @MainActor
    func testEveryCleanerHasAModuleRowBeforeItsScanFinishes() async {
        let first = GatedCleaner(id: "first")
        let second = GatedCleaner(id: "second")
        let store = CleanerStore(cleaners: [first, second])

        let refresh = Task { await store.refresh() }
        await first.waitUntilScanStarted()

        XCTAssertEqual(store.modules.map(\.id), ["first", "second"])
        XCTAssertEqual(store.modules.map(\.state), [.scanning, .scanning])

        await first.finishScan()
        await second.waitUntilScanStarted()
        await second.finishScan()
        await refresh.value
    }

    @MainActor
    func testUnavailableCleanerKeepsItsRowAndItsReason() async {
        let store = CleanerStore(cleaners: [StaticCleaner(availability: .unavailable(reason: "test.reason"))])

        await store.refresh()

        XCTAssertEqual(store.modules.map(\.state), [.unavailable(reason: "test.reason")])
        XCTAssertTrue(store.modules.allSatisfy { $0.items.isEmpty })
    }

    @MainActor
    func testPermissionBlockedCleanerCarriesThePermissionName() async {
        let store = CleanerStore(
            cleaners: [StaticCleaner(availability: .needsPermission(name: "test.permission"))]
        )

        await store.refresh()

        XCTAssertEqual(store.modules.map(\.state), [.needsPermission(name: "test.permission")])
    }

    @MainActor
    func testPartiallyFailedScanKeepsItsFailuresAlongsideReady() async throws {
        let failure = ScanFailure(id: "test.failure", title: "title", detail: "detail")
        let store = CleanerStore(cleaners: [StaticCleaner(items: [], failures: [failure])])

        await store.refresh()

        let module = try XCTUnwrap(store.modules.first)
        XCTAssertEqual(module.state, .ready)
        XCTAssertEqual(module.failures.map(\.id), ["test.failure"])
        XCTAssertTrue(module.hasNothingToShow)
        XCTAssertEqual(TabCaption.nothingFound(in: [module]), L("module.caption.unread"), "unread is not clean")
    }

    @MainActor
    func testTheSidebarFigureIsWhatTheButtonGivesBack() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: ScanModule.cache.id, items: [Self.item(id: "ready"), Self.item(id: "undecided", risk: .off)])
        ])
        let index = InstalledApplicationIndex()
        XCTAssertNil(TabCaption.badge(for: .cleanup, store: store, index: index))

        await store.refresh()

        XCTAssertEqual(TabCaption.badge(for: .cleanup, store: store, index: index), Int64(100).compactBytes)
        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 100)
    }

    @MainActor
    func testALandingModuleKeepsSelectionsMadeInAnotherOne() async throws {
        let slow = GatedCleaner(id: "slow", items: [Self.item(id: "slow-item")])
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [Self.item(id: "opt-in", risk: .off)]), slow]
        )

        let refresh = Task { await store.refresh() }
        await slow.waitUntilScanStarted()
        await waitUntil { store.modules.first?.state == .ready }
        store.selectedItemIDs.insert("opt-in")
        await slow.finishScan()
        await refresh.value

        XCTAssertTrue(store.selectedItemIDs.contains("opt-in"))
        XCTAssertTrue(store.selectedItemIDs.contains("slow-item"))
    }

    @MainActor
    func testARescanDropsSelectedIDsThatItsModuleNoLongerReports() async {
        var scan = 0
        let store = CleanerStore(makeCleaners: {
            defer { scan += 1 }
            return [StaticCleaner(items: [Self.item(id: scan == 0 ? "old" : "new")])]
        })

        await store.refresh()
        await store.refresh()

        XCTAssertEqual(store.selectedItemIDs, ["new"])
    }

    @MainActor
    func testTheModuleCaptionCountsEveryRowItsGroupHeadingsCount() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "one", groupID: "first"),
            Self.item(id: "two", groupID: "second"),
            Self.item(id: "note", risk: .info, groupID: "second"),
            Self.item(id: "only-note", risk: .info, groupID: "third")
        ])])

        await store.refresh()

        let module = try XCTUnwrap(store.modules.first)
        let headings = store.groups(in: module)
        XCTAssertEqual(module.displayedItemCount, headings.reduce(0) { $0 + $1.items.count })
        XCTAssertEqual(module.displayedItemCount, 4)
    }

    @MainActor
    func testTheOverviewCategoriesAddUpToTheCountBesideTheModuleName() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "one", groupID: "first"),
            Self.item(id: "two", groupID: "second"),
            Self.item(id: "note", risk: .info, groupID: "second"),
            Self.item(id: "only-note", risk: .info, groupID: "third"),
        ])])

        await store.refresh()

        let module = try XCTUnwrap(store.modules.first)
        let entries = store.categoryEntries(inDimension: .disk)
        let counted = entries.reduce(0) { total, entry in
            guard case .measured(let group) = entry else { return total }
            return total + group.items.count
        }
        XCTAssertEqual(counted, module.displayedItemCount)
        XCTAssertEqual(Set(entries.map(\.id)), ["first", "second", "third"])
    }

    // MARK: - Selecting a dimension

    @MainActor
    func testEveryDiskModuleContributesToTheDimensionTotals() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "first", items: [Self.item(id: "a")]),
            StaticCleaner(id: "second", items: [Self.item(id: "b"), Self.item(id: "c", risk: .off)]),
            StaticCleaner(id: "third", dimension: .memory, items: [Self.item(id: "d")]),
        ])

        await store.refresh()

        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 200)
        XCTAssertEqual(store.unselectedBytes(inDimension: .disk).bytes, 100)
        XCTAssertEqual(store.selectedCount(inDimension: .disk), 2)
        XCTAssertEqual(store.modules(in: .disk).map(\.id), ["first", "second"])
    }

    @MainActor
    func testATotalHoldingAPartialMeasurementIsALowerBound() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "first", items: [Self.item(id: "a", isPartialMeasurement: true)]),
            StaticCleaner(id: "second", items: [Self.item(id: "b", groupID: "group.whole")]),
        ])

        await store.refresh()

        XCTAssertEqual(
            store.selectedBytes(inDimension: .disk),
            EstimateTotal(bytes: 200, isLowerBound: true)
        )
        let whole = store.groups(inDimension: .disk).first { $0.id == "group.whole" }
        XCTAssertEqual(whole?.totalBytes, EstimateTotal(bytes: 100, isLowerBound: false))
        let short = store.groups(inDimension: .disk).first { $0.id == "group" }
        XCTAssertEqual(short?.totalBytes, EstimateTotal(bytes: 100, isLowerBound: true))
    }

    @MainActor
    func testDimensionGroupsCarryTheirModuleAndStayUnique() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "first", items: [Self.item(id: "a", groupID: "group.one")]),
            StaticCleaner(id: "second", items: [Self.item(id: "b", groupID: "group.two")]),
        ])

        await store.refresh()
        let groups = store.groups(inDimension: .disk)

        XCTAssertEqual(Set(groups.map(\.moduleID)), ["first", "second"])
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count)
    }

    @MainActor
    func testPlanningADimensionCoversEveryModuleInIt() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "first", items: [Self.item(id: "a")]),
            StaticCleaner(id: "second", items: [Self.item(id: "b")]),
        ])
        await store.refresh()

        store.planCleanup(inDimension: .disk)

        guard case .review(let plan) = store.cleanupPhase else {
            return XCTFail("beklenen .review, gelen \(store.cleanupPhase)")
        }
        XCTAssertEqual(plan.executable.map(\.itemID).sorted(), ["a", "b"])
    }

    // MARK: - What the figure promises

    @MainActor
    func testRowsThisVersionCannotRemoveAreListedButNotPriced() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "cache"),
            Self.item(id: "simulator", method: .signal(pid: 1, startTime: 0)),
        ])])

        await store.refresh()
        store.planCleanup(inDimension: .disk)

        guard case .review(let plan) = store.cleanupPhase else {
            return XCTFail("beklenen .review, gelen \(store.cleanupPhase)")
        }
        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, plan.estimatedBytes.bytes)
        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 100)
        XCTAssertEqual(store.selectedCount(inDimension: .disk), 1)
        XCTAssertFalse(store.selectedItemIDs.contains("simulator"))
        XCTAssertEqual(store.unavailableBytes(inDimension: .disk).bytes, 100)
        XCTAssertTrue(store.modules[0].actionableItems.map(\.id).contains("simulator"))
        let group = store.groups(inDimension: .disk).first
        XCTAssertEqual(group?.selectedBytes.bytes, 100)
        XCTAssertEqual(group?.totalBytes.bytes, 200)
    }

    @MainActor
    func testARowThisVersionCannotRemoveIsNeitherTickedNorPriced() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "simulator", risk: .off, method: .signal(pid: 1, startTime: 0)),
        ])])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)
        let simulator = try XCTUnwrap(module.items.first)

        XCTAssertFalse(store.canSelect(simulator))
        store.toggle(simulator)
        XCTAssertFalse(store.isSelected(simulator))

        store.selectedItemIDs.insert("simulator")
        XCTAssertEqual(store.removableSelectedCount(in: module), 0)
        XCTAssertEqual(store.selectedBytes(in: module).bytes, 0)
    }

    @MainActor
    func testSelectAllLeavesRowsThisVersionCannotExecuteWhereTheyAre() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "cache", risk: .off),
            Self.item(id: "runtime", risk: .off, method: .signal(pid: 1, startTime: 0)),
        ])])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)
        let group = try XCTUnwrap(store.groups(inDimension: .disk).first)

        store.setSelection(true, for: group.items)

        XCTAssertTrue(store.selectedItemIDs.contains("cache"))
        XCTAssertFalse(store.selectedItemIDs.contains("runtime"))
        XCTAssertEqual(store.selectedCount(in: module), 1)
    }

    @MainActor
    func testARowOnAnotherDiskIsNamedApartFromTheVolumeTheScreenDraws() async {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )

        await store.refresh()

        XCTAssertEqual(store.displayedVolumeURL?.path, "/")
        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 100)
        XCTAssertEqual(store.selectedCount(inDimension: .disk), 1)
        XCTAssertEqual(store.otherVolumeBytes(inDimension: .disk).bytes, 100)
    }

    @MainActor
    func testAStoppedScanLeavesNoModuleClaimingItWasMeasured() async throws {
        let first = GatedCleaner(id: "cache")
        let second = GatedCleaner(id: "user-junk")
        let store = CleanerStore(cleaners: [first, second])

        let refresh = Task { await store.refresh() }
        await first.waitUntilScanStarted()
        await second.waitUntilScanStarted()
        store.stopScan()
        await first.finishScan()
        await second.finishScan()
        await refresh.value

        XCTAssertEqual(store.scanStatus, .stopped)
        XCTAssertEqual(store.modules.map(\.state), [.stopped, .stopped])
        XCTAssertNil(store.measuringModuleID)
        XCTAssertFalse(store.isScanning)
    }

    @MainActor
    func testAScanAfterAStoppedOneReportsItselfComplete() async throws {
        let first = GatedCleaner(id: "cache")
        let store = CleanerStore(cleaners: [first])

        let stopped = Task { await store.refresh() }
        await first.waitUntilScanStarted()
        store.stopScan()
        await first.finishScan()
        await stopped.value
        XCTAssertEqual(store.scanStatus, .stopped)

        let again = Task { await store.refresh() }
        await first.waitUntilScanStarted()
        await first.finishScan()
        await again.value

        XCTAssertEqual(store.scanStatus, .complete)
    }

    @MainActor
    func testASlowModuleIsMeasuredAfterEveryScanWithoutBeingAsked() async throws {
        let slow = StaticCleaner(
            id: "large",
            items: [Self.item(id: "big")],
            measuresAfterScan: true
        )
        let store = CleanerStore(cleaners: [StaticCleaner(id: "cache"), slow])

        await store.refresh()
        await waitUntil { store.modules[1].state == .ready }

        XCTAssertEqual(store.modules[1].items.map(\.id), ["big"])

        await store.refresh()
        await waitUntil { await slow.scanCount == 2 }
        await waitUntil { store.modules[1].state == .ready }
    }

    @MainActor
    func testASlowModuleWaitingItsTurnIsQueued() async throws {
        let first = StaticCleaner(id: "projects", measuresAfterScan: true)
        let second = StaticCleaner(id: "large", items: [Self.item(id: "big")], measuresAfterScan: true)
        let store = CleanerStore(cleaners: [StaticCleaner(id: "cache"), first, second])

        await store.refresh()

        XCTAssertEqual(store.activity(of: [store.modules[2]]), .queued)
        await waitUntil { store.modules[2].state == .ready }
        guard case .measured = store.activity(of: [store.modules[2]]) else {
            return XCTFail("a measured module did not say when")
        }
    }

    @MainActor
    func testARoutineIsSavedAsTheCategoriesTheSelectionTouches() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "a", groupID: "xcode"),
            Self.item(id: "b", groupID: "xcode"),
            Self.item(id: "c", groupID: "trash"),
        ])])
        await store.refresh()
        store.selectedItemIDs = ["a"]

        XCTAssertEqual(store.selectedGroupIDs(inDimension: .disk), ["xcode"])
    }

    @MainActor
    func testRunningARoutineTicksItsCategoriesAndClearsTheRest() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "a", groupID: "xcode"),
            Self.item(id: "b", groupID: "xcode"),
            Self.item(id: "c", groupID: "trash"),
        ])])
        await store.refresh()
        store.selectedItemIDs = ["c"]

        store.applyRoutine(groupIDs: ["xcode"], inDimension: .disk)

        XCTAssertEqual(store.selectedItemIDs, ["a", "b"])
    }

    @MainActor
    func testARoutineCannotTickALockedRowThatNobodyHasOpened() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "plain", groupID: "backups"),
            Self.item(id: "locked", risk: .locked, groupID: "backups"),
        ])])
        await store.refresh()

        store.applyRoutine(groupIDs: ["backups"], inDimension: .disk)

        XCTAssertEqual(store.selectedItemIDs, ["plain"])
    }

    @MainActor
    func testARoutineOnlyNamesCategoriesThisScanProduced() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "a", groupID: "xcode"),
        ])])
        await store.refresh()

        let titles = store.routineGroupTitles(["xcode", "gone"], inDimension: .disk)

        XCTAssertEqual(titles.count, 1)
    }

    @MainActor
    func testEachDiskIsPricedWithWhatWasFoundOnItAndUnplacedRowsGoToTheBootDisk() async {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "unplaced", volumeURL: nil),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
                Self.item(id: "undecided", risk: .off, volumeURL: URL(fileURLWithPath: "/")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )

        await store.refresh()

        XCTAssertEqual(store.selectedBytes(onVolume: Self.disk(at: "/", isBoot: true)).bytes, 200, "what waits for a decision is not promised")
        XCTAssertEqual(store.selectedBytes(onVolume: Self.disk(at: "/Volumes/Yedek")).bytes, 100)
    }

    private static func disk(at path: String, isBoot: Bool = false) -> VolumeReading {
        VolumeReading(
            url: URL(fileURLWithPath: path),
            name: path,
            totalBytes: 1_000,
            availableBytes: 400,
            isInternal: isBoot,
            isReadOnly: false,
            isBoot: isBoot
        )
    }

    @MainActor
    func testTheDimensionPlanCoversOnlyTheVolumeItsFigureIsAbout() async {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )
        await store.refresh()

        store.planCleanup(inDimension: .disk)

        guard case .review(let plan) = store.cleanupPhase else {
            return XCTFail("beklenen .review, gelen \(store.cleanupPhase)")
        }
        XCTAssertEqual(plan.executable.map(\.itemID), ["home"])
        XCTAssertEqual(plan.estimatedBytes.bytes, store.selectedBytes(inDimension: .disk).bytes)
    }

    @MainActor
    func testACategoryRowPricesTheSameSelectionTheHeadlineDoes() async throws {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )
        await store.refresh()

        let group = try XCTUnwrap(store.groups(inDimension: .disk).first)
        XCTAssertEqual(group.selectedBytes.bytes, store.selectedBytes(inDimension: .disk).bytes)
        XCTAssertEqual(group.selectedBytes.bytes, 100)
        XCTAssertEqual(group.totalBytes.bytes, 200)
    }

    @MainActor
    func testAModuleNamesTheBytesOfItsOwnRowsThatSitOnAnotherDisk() async throws {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )
        await store.refresh()

        let module = try XCTUnwrap(store.modules.first)
        XCTAssertEqual(store.otherVolumeBytes(in: module).bytes, 100)
    }

    @MainActor
    func testAModulePricesTheSameSelectionTheOverviewDoes() async throws {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertEqual(store.selectedBytes(in: module), store.selectedBytes(inDimension: .disk))
        XCTAssertEqual(store.selectedBytes(in: module).bytes, 100)
        XCTAssertEqual(store.otherVolumeBytes(in: module).bytes, 100)
    }

    @MainActor
    func testTheModuleButtonNamesTheDiskEachPartOfItsPromiseIsOn() async throws {
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "home", volumeURL: URL(fileURLWithPath: "/")),
                Self.item(id: "external", volumeURL: URL(fileURLWithPath: "/Volumes/Yedek")),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertEqual(
            store.cleanupPromise(in: module),
            .split(
                here: EstimateTotal(bytes: 100, isLowerBound: false),
                elsewhere: EstimateTotal(bytes: 100, isLowerBound: false)
            )
        )

        store.selectedItemIDs.remove("home")
        XCTAssertEqual(
            store.cleanupPromise(in: module),
            .elsewhere(EstimateTotal(bytes: 100, isLowerBound: false))
        )

        store.selectedItemIDs.remove("external")
        XCTAssertEqual(store.cleanupPromise(in: module), .nothingSelected)
        XCTAssertFalse(store.cleanupPromise(in: module).isExecutable)
    }

    @MainActor
    func testAPromiseBuiltOnlyFromTicksThePlanCannotRunStatesNoFigure() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "runtime", risk: .off, method: .signal(pid: 1, startTime: 0)),
        ])])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)
        store.selectedItemIDs.insert("runtime")

        XCTAssertEqual(store.cleanupPromise(in: module), .nothingExecutable)
    }

    // MARK: - What a module may print about itself

    @MainActor
    func testAModuleWithNoAnswerYetHasNoFiguresToPrint() async throws {
        let cleaner = GatedCleaner()
        let store = CleanerStore(cleaner: cleaner)

        let refresh = Task { await store.refresh() }
        await cleaner.waitUntilScanStarted()
        let scanning = try XCTUnwrap(store.modules.first)
        XCTAssertEqual(store.summary(of: scanning), .notMeasured)

        await cleaner.finishScan()
        await refresh.value

        let ready = try XCTUnwrap(store.modules.first)
        guard case .bytes = store.summary(of: ready) else {
            return XCTFail("figures appear once measured")
        }
    }

    @MainActor
    func testAModuleThatCouldNotRunHasNoFiguresEither() async throws {
        let store = CleanerStore(cleaners: [
            StaticCleaner(availability: .unavailable(reason: "Docker is off")),
        ])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertEqual(store.summary(of: module), .notMeasured)
    }

    @MainActor
    func testTheCountUnderTheListIsTheCountBesideTheModuleName() async throws {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [
            Self.item(id: "cache"),
            Self.item(id: "runtime", risk: .off, method: .signal(pid: 1, startTime: 0)),
            Self.item(id: "note", risk: .info),
        ])])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertEqual(
            store.selectionCount(in: module),
            SelectionCount(selected: 1, listed: 3)
        )
        XCTAssertEqual(store.selectionCount(in: module).listed, module.displayedItemCount)
    }

    // MARK: - One scale per dimension

    @MainActor
    func testAMountTheSystemDoesNotListIsNotADiskOfItsOwn() async {
        let cryptex = URL(
            fileURLWithPath: "/Library/Developer/CoreSimulator/Cryptex/Images/bundle/SimRuntimeBundle-EF30"
        )
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(
                    id: "runtime",
                    risk: .off,
                    method: .signal(pid: 1, startTime: 0),
                    volumeURL: cryptex
                ),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: { [URL(fileURLWithPath: "/")] }
        )

        await store.refresh()

        XCTAssertEqual(store.otherVolumeBytes(inDimension: .disk).bytes, 0)
        XCTAssertEqual(store.unavailableBytes(inDimension: .disk).bytes, 100)
    }

    @MainActor
    func testAHiddenMountInsideAnotherDiskBelongsToThatDisk() async {
        let image = URL(fileURLWithPath: "/Volumes/Yedek/images/backup.sparsebundle/mount")
        let store = CleanerStore(
            cleaners: [StaticCleaner(items: [
                Self.item(id: "external", volumeURL: image),
            ])],
            homeDirectory: URL(fileURLWithPath: "/"),
            listedVolumes: Self.twoDisks
        )

        await store.refresh()

        XCTAssertEqual(store.otherVolumeBytes(inDimension: .disk).bytes, 100)
        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 0)
    }

    // MARK: - Capacity

    @MainActor
    func testATransientCapacityFailureDoesNotOutliveTheScanThatCausedIt() async throws {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("CleanerStoreTests-\(UUID().uuidString)")
        let store = CleanerStore(cleaners: [StaticCleaner()], homeDirectory: missing)

        await store.refresh()
        XCTAssertNotNil(store.lastError)
        XCTAssertNil(store.totalBytes)
        XCTAssertNil(store.displayedVolumeURL)

        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: missing) }
        await store.refresh()

        XCTAssertNil(store.lastError)
        XCTAssertNotNil(store.totalBytes)
        XCTAssertNotNil(store.usedBytes)
    }

    // MARK: - Access

    @MainActor
    func testStoreClaimsFullDiskAccessOnlyThroughTheReport() async {
        let denied = UnreadablePath(
            url: URL(fileURLWithPath: "/tmp/soapido-store/blocked"),
            root: nil,
            errnoValue: EPERM
        )
        let systemProtected = CleanerStore(
            cleaners: [StaticCleaner(unreadablePaths: [denied])],
            accessProbe: AccessProbe(fileSystem: Self.deniedStat, currentUserID: 501),
            fullDiskAccess: { .notGranted },
            codeSignature: { .unsigned }
        )
        let privacyBlocked = CleanerStore(
            cleaners: [StaticCleaner(unreadablePaths: [denied])],
            accessProbe: AccessProbe(fileSystem: Self.deniedRead, currentUserID: 501),
            fullDiskAccess: { .notGranted },
            codeSignature: { .unsigned }
        )

        await systemProtected.refresh()
        await privacyBlocked.refresh()

        XCTAssertFalse(systemProtected.accessReport.fullDiskAccessWouldHelp)
        XCTAssertEqual(systemProtected.accessReport.obstacles.map(\.kind), [.systemProtected])
        XCTAssertTrue(privacyBlocked.accessReport.fullDiskAccessWouldHelp)
    }

    @MainActor
    func testAccessReportIsReplacedNotAccumulatedAcrossRefreshes() async {
        let denied = UnreadablePath(
            url: URL(fileURLWithPath: "/tmp/soapido-store/blocked"),
            root: nil,
            errnoValue: EPERM
        )
        let store = CleanerStore(
            cleaners: [StaticCleaner(unreadablePaths: [denied])],
            accessProbe: AccessProbe(fileSystem: Self.deniedRead, currentUserID: 501),
            fullDiskAccess: { .notGranted },
            codeSignature: { .signed }
        )

        await store.refresh()
        await store.refresh()

        XCTAssertEqual(store.accessReport.obstacles.count, 1)
    }

    private static let deniedStat = AccessFileSystem(
        inspect: { _ in .failure(errnoValue: EPERM) },
        read: { _, _ in EPERM }
    )

    private static let deniedRead = AccessFileSystem(
        inspect: { _ in .facts(AccessFacts(userID: 501, mode: 0o700, flags: 0, isDirectory: true)) },
        read: { _, _ in EPERM }
    )

    private static let twoDisks: @Sendable () -> [URL] = {
        [URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/Volumes/Yedek")]
    }

    // MARK: - What the overview's button may not take

    @MainActor
    func testTheOverviewCleanupLeavesTheUninstallersRowsAlone() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache", items: [Self.item(id: "cache.row")]),
            StaticCleaner(id: "uninstaller", items: [Self.item(id: "uninstall.bundle.zoom")]),
        ])
        await store.refresh()
        store.planCleanup(inDimension: .disk)

        guard case .review(let plan) = store.cleanupPhase else {
            return XCTFail("no sheet: \(store.cleanupPhase)")
        }

        XCTAssertEqual(plan.entries.map(\.itemID), ["cache.row"])
    }

    @MainActor
    func testTheOverviewFigureLeavesTheUninstallersRowsOut() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "uninstaller", items: [Self.item(id: "uninstall.bundle.zoom")]),
        ])
        await store.refresh()

        XCTAssertEqual(store.selectedBytes(inDimension: .disk).bytes, 0)
    }

    @MainActor
    func testTheUninstallersOwnScreenStillRemovesThem() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "uninstaller", items: [Self.item(id: "uninstall.bundle.zoom")]),
        ])
        await store.refresh()
        guard let module = store.modules.first(where: { $0.id == "uninstaller" }) else {
            return XCTFail("no module")
        }
        store.planCleanup(for: module)

        guard case .review(let plan) = store.cleanupPhase else {
            return XCTFail("no sheet")
        }
        XCTAssertEqual(plan.entries.map(\.itemID), ["uninstall.bundle.zoom"])
    }

    // MARK: - Ending a process

    @MainActor
    func testEndingAProcessTakesItsRowAway() async {
        let store = CleanerStore(cleaners: [StaticCleaner(id: "memory", dimension: .memory, items: [
            Self.processItem(id: "memory.process.4181", pid: 4_181),
        ])])
        await store.refresh()

        var asked: [pid_t] = []
        await store.endProcess(itemID: "memory.process.4181", terminate: { pid, _ in asked.append(pid) })

        XCTAssertEqual(asked, [4_181])
        XCTAssertTrue(store.modules.flatMap(\.items).isEmpty)
    }

    @MainActor
    func testARowStaysWhenTheProcessWouldNotEnd() async {
        let store = CleanerStore(cleaners: [StaticCleaner(id: "memory", dimension: .memory, items: [
            Self.processItem(id: "memory.process.4181", pid: 4_181),
        ])])
        await store.refresh()

        await store.endProcess(itemID: "memory.process.4181", terminate: { _, _ in
            throw MemoryCleanerError.signalFailed(pid: 4_181, errno: 1)
        })

        XCTAssertEqual(store.modules.flatMap(\.items).count, 1)
        XCTAssertNotNil(store.processError)
    }

    private static func processItem(id: String, pid: pid_t) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: CleanupGroups.memoryProcesses,
            title: "node",
            path: nil,
            dimension: .memory,
            logicalBytes: 60_000_000,
            reclaimableBytes: 60_000_000,
            evidence: .certain,
            risk: .off,
            method: .signal(pid: pid, startTime: 1),
            reversibility: .none,
            warning: nil,
            preconditions: []
        )
    }

    // MARK: - Choosing the method where the decision is made

    @MainActor
    func testTheSheetCanBeSwitchedToTheOtherMethodAndTheRowsFollow() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [Self.removableItem])])
        await store.refresh()
        store.planCleanup(inDimension: .disk)

        guard case .review(let trashing) = store.cleanupPhase else {
            return XCTFail("no sheet: \(store.cleanupPhase)")
        }
        XCTAssertEqual(trashing.entries.first?.action, .trash)

        store.replanCleanup(using: .permanent)

        guard case .review(let deleting) = store.cleanupPhase else {
            return XCTFail("the sheet closed")
        }
        XCTAssertEqual(deleting.entries.first?.action, .delete)
        XCTAssertEqual(store.plannedMethod, .permanent)
    }

    @MainActor
    func testTheMethodCannotBeSwitchedWhenNoSheetIsOpen() async {
        let store = CleanerStore(cleaners: [StaticCleaner(items: [Self.removableItem])])
        await store.refresh()

        store.replanCleanup(using: .permanent)

        guard case .idle = store.cleanupPhase else {
            return XCTFail("a sheet appeared from nowhere: \(store.cleanupPhase)")
        }
    }

    // MARK: - How long the walk took

    @MainActor
    func testEachModuleRemembersHowLongItsOwnWalkTook() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache", items: [Self.sized(id: "a", groupID: "group", bytes: 10)]),
            StaticCleaner(id: "memory", dimension: .memory, items: []),
        ])

        await store.refresh()

        for module in store.modules {
            let took = module.scanDuration
            XCTAssertNotNil(took, module.id)
            XCTAssertGreaterThanOrEqual(took ?? -1, 0, module.id)
        }
    }

    @MainActor
    func testTheScanTotalIsWhatItsModulesTookBetweenThem() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache", items: []),
            StaticCleaner(id: "docker", items: []),
        ])

        await store.refresh()

        let parts = store.modules.compactMap(\.scanDuration).reduce(0, +)
        let total = try? XCTUnwrap(store.lastScanDuration)
        XCTAssertNotNil(total)
        XCTAssertGreaterThanOrEqual(total ?? 0, parts - 0.001)
    }

    @MainActor
    func testTheSlowestModuleIsTheOneThatTookTheLongest() async {
        let store = CleanerStore(cleaners: [
            SlowCleaner(id: "cache", seconds: 0.05),
            SlowCleaner(id: "docker", seconds: 0.2),
            SlowCleaner(id: "memory", seconds: 0.01),
        ])

        await store.refresh()

        XCTAssertEqual(store.slowestModule()?.id, "docker")
    }

    // MARK: - The three biggest things the scan found

    @MainActor
    func testTheThreeBiggestCategoriesAreNamedLargestFirst() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache", items: [
                Self.sized(id: "xcode", groupID: CacheGroup.xcode, bytes: 5_000_000_000),
                Self.sized(id: "sim", groupID: CacheGroup.simulator, bytes: 9_000_000_000),
                Self.sized(id: "pkg", groupID: CacheGroup.packageManagers, bytes: 1_000_000_000),
                Self.sized(id: "tmp", groupID: CacheGroup.temporary, bytes: 4_000),
            ]),
        ])

        await store.refresh()

        XCTAssertEqual(
            store.biggestCategories(limit: 3).map(\.id),
            [CacheGroup.simulator, CacheGroup.xcode, CacheGroup.packageManagers]
        )
    }

    @MainActor
    func testAHeadingWithNothingUnderItIsNeverAmongTheBiggest() async {
        let store = CleanerStore(cleaners: [
            StaticCleaner(id: "cache", items: [
                Self.sized(id: "xcode", groupID: CacheGroup.xcode, bytes: 7_000_000),
                Self.sized(id: "empty", groupID: CacheGroup.simulator, bytes: 0),
            ]),
        ])

        await store.refresh()

        XCTAssertEqual(store.biggestCategories(limit: 3).map(\.id), [CacheGroup.xcode])
    }

    private static func sized(id: String, groupID: String, bytes: Int64) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: id,
            path: URL(fileURLWithPath: "/tmp/soapido-store/\(id)"),
            dimension: .disk,
            logicalBytes: bytes,
            reclaimableBytes: bytes,
            evidence: .certain,
            risk: .on,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
    }

    private static func item(
        id: String,
        risk: RiskTier = .on,
        groupID: String = "group",
        isPartialMeasurement: Bool = false,
        method: RemovalMethod = .trash,
        volumeURL: URL? = nil
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: id,
            path: URL(fileURLWithPath: "/tmp/soapido-store/\(id)"),
            dimension: .disk,
            logicalBytes: 100,
            reclaimableBytes: 100,
            evidence: .certain,
            risk: risk,
            method: method,
            reversibility: .trash,
            warning: nil,
            preconditions: [],
            isPartialMeasurement: isPartialMeasurement,
            volumeURL: volumeURL
        )
    }

    private static var removableItem: CleanupItem {
        CleanupItem(
            id: "removable",
            groupID: "group",
            title: "removable",
            path: URL(fileURLWithPath: "/tmp/soapido-store/a"),
            dimension: .disk,
            logicalBytes: 100,
            reclaimableBytes: 100,
            evidence: .certain,
            risk: .on,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
    }
}

private final class StubRemovalRunner: RemovalRunning, @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private let blocks: Bool
    private let removedPaths: [String]
    private var plans: [RemovalPlan] = []

    init(blocks: Bool = false, removedPaths: [String] = []) {
        self.blocks = blocks
        self.removedPaths = removedPaths
    }

    func run(
        plan: RemovalPlan,
        reporting: @escaping @Sendable (RemovalProgress) -> Void
    ) -> RemovalRunResult {
        lock.lock()
        plans.append(plan)
        lock.unlock()
        if blocks { gate.wait() }
        return RemovalRunResult(
            items: plan.executable.map { entry in
                RemovalItemResult(
                    itemID: entry.itemID,
                    title: entry.title,
                    action: entry.action,
                    attempts: removedPaths.map { path in
                        RemovalAttempt(
                            path: URL(fileURLWithPath: path),
                            outcome: .removed(record: Self.record(path: path), logFailure: nil)
                        )
                    }
                )
            },
            gains: [VolumeGain(
                volumeURL: plan.volumeURL,
                volumeName: nil,
                gainBytes: 0,
                failure: nil
            )],
            finishedAt: Date()
        )
    }

    func release() { gate.signal() }

    var runCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return plans.count
    }

    var plannedItemIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return plans.flatMap { $0.executable.map(\.itemID) }
    }

    static func record(path: String) -> RemovalRecord {
        RemovalRecord(
            path: path,
            logicalBytes: 100,
            allocatedBytes: 100,
            unreadableFiles: 0,
            cloneStatusUnknownFiles: 0,
            evidence: .certain,
            method: "trash",
            trashedURL: nil,
            timestamp: Date()
        )
    }
}

private actor StaticCleaner: Cleaner {
    nonisolated let id: String
    nonisolated let title = "Static"
    nonisolated let dimension: ResourceDimension
    nonisolated let measuresAfterScan: Bool
    nonisolated var joinsDimensionCleanup: Bool { id != "uninstaller" }

    private let items: [CleanupItem]
    private let failures: [ScanFailure]
    private let unreadablePaths: [UnreadablePath]
    private let availability: Availability
    private(set) var scanCount = 0

    init(
        id: String = "static",
        dimension: ResourceDimension = .disk,
        items: [CleanupItem] = [],
        failures: [ScanFailure] = [],
        unreadablePaths: [UnreadablePath] = [],
        availability: Availability = .available,
        measuresAfterScan: Bool = false
    ) {
        self.id = id
        self.dimension = dimension
        self.measuresAfterScan = measuresAfterScan
        self.items = items
        self.failures = failures
        self.unreadablePaths = unreadablePaths
        self.availability = availability
    }

    func probe() async -> Availability { availability }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        scanCount += 1
        return ScanResult(
            items: items,
            unreadablePaths: unreadablePaths,
            unreadableFileCount: unreadablePaths.count,
            failures: failures
        )
    }
}

@MainActor
private final class Flag {
    var isSet = false
}

private actor GatedCleaner: Cleaner {
    nonisolated let id: String
    nonisolated let title = "Test"
    nonisolated let dimension = ResourceDimension.disk
    nonisolated let plannedGroupIDs: [String]

    private let items: [CleanupItem]
    private var hasStarted = false
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var scanCount = 0

    init(id: String = "gated", items: [CleanupItem] = [], plannedGroupIDs: [String] = []) {
        self.id = id
        self.items = items
        self.plannedGroupIDs = plannedGroupIDs
    }

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        scanCount += 1
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            hasStarted = true
        }
        return ScanResult(items: items)
    }

    func waitUntilScanStarted() async {
        while !hasStarted { await Task.yield() }
    }

    func finishScan() {
        continuation?.resume()
        continuation = nil
        hasStarted = false
    }
}

@MainActor
private func waitUntil(
    _ condition: @MainActor () async -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    for _ in 0..<2000 {
        if await condition() { return }
        await Task.yield()
    }
    XCTFail("the condition was not met in time", file: file, line: line)
}

private actor SlowCleaner: Cleaner {
    nonisolated let id: String
    nonisolated let title = "Slow"
    nonisolated let dimension = ResourceDimension.disk

    private let seconds: Double

    init(id: String, seconds: Double) {
        self.id = id
        self.seconds = seconds
    }

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return ScanResult(items: [])
    }
}
