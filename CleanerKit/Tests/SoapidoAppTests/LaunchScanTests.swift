import CleanerKit
import os
import XCTest
@testable import SoapidoApp

@MainActor
final class LaunchScanTests: XCTestCase {
    func testTwoLaunchRequestsRunOneScan() async {
        let cleaner = CountingCleaner()
        let store = CleanerStore(cleaner: cleaner)

        async let first: Void = store.scanIfNeeded()
        async let second: Void = store.scanIfNeeded()
        _ = await (first, second)

        let scanCount = await cleaner.scanCount
        XCTAssertEqual(scanCount, 1)
        XCTAssertTrue(store.hasScanned)
    }

    func testAJoiningCallerReturnsOnlyAfterTheRunningScanHasFilledTheStore() async {
        let cleaner = CountingCleaner(items: [Self.item], gated: true)
        let store = CleanerStore(cleaner: cleaner)

        let starter = Task { await store.refresh() }
        await cleaner.waitUntilScanStarted()
        let joiner = Task { () -> Int in
            await store.refresh()
            return store.modules.reduce(0) { $0 + $1.items.count }
        }
        for _ in 0..<100 { await Task.yield() }
        await cleaner.finishScan()

        let itemsVisibleToTheJoiner = await joiner.value
        await starter.value

        XCTAssertEqual(itemsVisibleToTheJoiner, 1)
        let scanCount = await cleaner.scanCount
        XCTAssertEqual(scanCount, 1)
    }

    func testASecondRequestAfterAnEmptyResultStartsNothing() async {
        let cleaner = CountingCleaner(availability: .unavailable(reason: "test.reason"))
        let store = CleanerStore(cleaner: cleaner)

        await store.scanIfNeeded()
        await store.scanIfNeeded()

        XCTAssertEqual(store.modules.map(\.state), [.unavailable(reason: "test.reason")])
        XCTAssertTrue(store.modules.allSatisfy { $0.items.isEmpty })
        XCTAssertTrue(store.hasScanned)
        let probeCount = await cleaner.probeCount
        XCTAssertEqual(probeCount, 1)
    }

    func testAScreenOpeningWithoutAScanStillReadsTheVolume() async {
        let cleaner = CountingCleaner()
        let store = CleanerStore(cleaner: cleaner)

        await store.open(scanning: false)

        let scanCount = await cleaner.scanCount
        XCTAssertEqual(scanCount, 0)
        XCTAssertFalse(store.hasScanned)
        XCTAssertEqual(store.scanStatus, .notScannedYet)
        XCTAssertNotNil(store.totalBytes)
        XCTAssertNotNil(store.usedBytes)
    }

    func testAScreenOpeningWithTheLaunchScanOnRunsIt() async {
        let cleaner = CountingCleaner()
        let store = CleanerStore(cleaner: cleaner)

        await store.open(scanning: true)

        let scanCount = await cleaner.scanCount
        XCTAssertEqual(scanCount, 1)
        XCTAssertTrue(store.hasScanned)
    }

    func testAnOpeningSoonAfterAScanDoesNotScanAgain() async throws {
        for (age, scans) in [(3600.0, 0), (LastScan.freshness + 60, 1)] {
            let defaults = InMemoryDefaults()
            LastScan(
                finishedAt: Date().addingTimeInterval(-age), safe: .zero, waiting: .zero,
                largest: [.init(id: "group", moduleID: "cache", title: "Xcode", size: .zero)]
            ).save(to: defaults)
            let cleaner = CountingCleaner()
            let store = CleanerStore(cleaners: [cleaner], defaults: defaults)

            XCTAssertEqual(store.largestCategories.map(\.title), ["Xcode"])
            await store.open(scanning: true)

            let scanCount = await cleaner.scanCount
            XCTAssertEqual(scanCount, scans)
        }
    }

    func testRefreshScansAgainEvenAfterACompletedScan() async {
        let cleaner = CountingCleaner()
        let store = CleanerStore(cleaner: cleaner)

        await store.refresh()
        await store.refresh()

        let scanCount = await cleaner.scanCount
        XCTAssertEqual(scanCount, 2)
    }

    func testManyReportsMoveTheFeedOneStep() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let store = CleanerStore(cleaner: ChattyCleaner(gate: gate))
        let scan = Task { await store.refresh() }

        while store.scanFeed.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        XCTAssertLessThan(store.scanFeed.count, CleanerStore.feedLength)
        XCTAssertEqual(store.modules.map(\.partialItemCount), [ChattyCleaner.reports])
        open.finish()
        await scan.value
        XCTAssertTrue(store.scanFeed.isEmpty)
    }

    func testWhatIsMeasuredAfterTheScanGivesWayAndStaysQuiet() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let cleaner = ChattyCleaner(measuresAfterScan: true, gate: gate)
        let store = CleanerStore(cleaner: cleaner)

        await store.refresh()
        while store.modules.first?.partialItemCount == 0 { try await Task.sleep(for: .milliseconds(10)) }

        XCTAssertTrue(store.scanFeed.isEmpty)
        XCTAssertEqual(cleaner.priority.withLock { $0 }, .utility)
        open.finish()
    }

    func testOpeningTheTabLiftsWhatWasGivingWay() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let cleaner = ChattyCleaner(measuresAfterScan: true, gate: gate)
        let store = CleanerStore(cleaner: cleaner)
        await store.refresh()
        while store.modules.first?.partialItemCount == 0 { try await Task.sleep(for: .milliseconds(10)) }

        let waiting = Task(priority: .userInitiated) { await store.readNow(store.modules) }
        try await Task.sleep(for: .milliseconds(50))
        open.finish()
        await waiting.value

        let priority = try XCTUnwrap(cleaner.priority.withLock { $0 })
        XCTAssertGreaterThanOrEqual(priority, .userInitiated)
        XCTAssertEqual(store.modules.map(\.state), [.ready])
    }

    func testAListReadDuringTheScanIsNotReadAgainAfterIt() async throws {
        let (scanGate, openScan) = AsyncStream.makeStream(of: Void.self)
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let opened = ChattyCleaner(id: "opened", measuresAfterScan: true, gate: gate)
        let store = CleanerStore(cleaners: [ChattyCleaner(gate: scanGate), opened])
        let scan = Task { await store.refresh() }
        while store.modules.count < 2 { try await Task.sleep(for: .milliseconds(10)) }

        await store.readNow(store.modules.filter { $0.id == "opened" })
        while opened.scans.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        openScan.finish()
        await scan.value
        open.finish()
        while store.modules.contains(where: { $0.state == .scanning }) { try await Task.sleep(for: .milliseconds(10)) }

        XCTAssertEqual(opened.scans.withLock { $0 }, 1)
    }

    private static var item: CleanupItem {
        CleanupItem(
            id: "counted",
            groupID: "group",
            title: "counted",
            path: URL(fileURLWithPath: "/tmp/soapido-launch/a"),
            dimension: .disk,
            logicalBytes: 10,
            reclaimableBytes: 10,
            evidence: .certain,
            risk: .on,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
    }
}

private struct ChattyCleaner: Cleaner {
    static let reports = 200

    var id = "chatty"
    let title = "Chatty"
    let dimension = ResourceDimension.disk
    var measuresAfterScan = false
    let gate: AsyncStream<Void>
    let priority = OSAllocatedUnfairLock<TaskPriority?>(initialState: nil)
    let scans = OSAllocatedUnfairLock(initialState: 0)

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        scans.withLock { $0 += 1 }
        priority.withLock { $0 = Task.currentPriority }
        for count in 1...Self.reports {
            reporting(ScanProgress(subject: "/file-\(count)", itemsFound: count))
        }
        for await _ in gate {}
        priority.withLock { $0 = Task.currentPriority }
        return ScanResult(items: [])
    }
}

private actor CountingCleaner: Cleaner {
    nonisolated let id = "counting"
    nonisolated let title = "Counting"
    nonisolated let dimension = ResourceDimension.disk

    private let items: [CleanupItem]
    private let availability: Availability
    private let isGated: Bool
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var hasStarted = false
    private var isReleased = false
    private(set) var probeCount = 0
    private(set) var scanCount = 0

    init(items: [CleanupItem] = [], availability: Availability = .available, gated: Bool = false) {
        self.items = items
        self.availability = availability
        self.isGated = gated
    }

    func probe() async -> Availability {
        probeCount += 1
        return availability
    }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        scanCount += 1
        hasStarted = true
        if isGated, !isReleased {
            await withCheckedContinuation { continuation in self.continuations.append(continuation) }
        }
        return ScanResult(items: items)
    }

    func waitUntilScanStarted() async {
        while !hasStarted { await Task.yield() }
    }

    func finishScan() {
        isReleased = true
        for continuation in continuations { continuation.resume() }
        continuations = []
    }
}
