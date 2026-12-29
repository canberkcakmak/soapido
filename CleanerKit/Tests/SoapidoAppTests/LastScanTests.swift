import XCTest
@testable import CleanerKit
@testable import SoapidoApp

@MainActor
final class LastScanTests: XCTestCase {
    func testAFinishedScanIsThereAtTheNextLaunch() async throws {
        let store = InMemoryDefaults.Store()
        let first = CleanerStore(
            cleaners: [FixedCleaner(items: [Self.item(id: "tmp", bytes: 4_096, risk: .on)])],
            defaults: InMemoryDefaults(store: store)
        )
        await first.refresh()

        let relaunched = CleanerStore(cleaners: [], defaults: InMemoryDefaults(store: store))

        let last = try XCTUnwrap(relaunched.lastScan)
        XCTAssertEqual(last.safe.bytes, 4_096)
        XCTAssertTrue(relaunched.modules.isEmpty, "rows are never restored")
    }

    func testAStoppedScanLeavesTheLastFinishedOneInPlace() async throws {
        let defaults = InMemoryDefaults()
        let done = CleanerStore(
            cleaners: [FixedCleaner(items: [Self.item(id: "tmp", bytes: 4_096, risk: .on)])],
            defaults: defaults
        )
        await done.refresh()
        let before = try XCTUnwrap(done.lastScan)

        let gated = StopWatchCleaner()
        let stopped = CleanerStore(cleaners: [gated], defaults: defaults)
        let refresh = Task { await stopped.refresh() }
        await gated.waitUntilStarted()
        stopped.stopScan()
        await refresh.value

        XCTAssertEqual(stopped.lastScan, before)
    }

    func testWithoutAPlaceToKeepThemTheFiguresLastOnlyThisLaunch() async {
        let store = CleanerStore(cleaners: [FixedCleaner(items: [])])
        await store.refresh()

        XCTAssertNotNil(store.lastScan)
        XCTAssertNil(CleanerStore(cleaners: []).lastScan)
    }

    private static func item(id: String, bytes: Int64, risk: RiskTier) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: CacheGroup.temporary,
            title: id,
            path: URL(fileURLWithPath: "/tmp/\(id)"),
            dimension: .disk,
            logicalBytes: bytes,
            reclaimableBytes: bytes,
            evidence: .certain,
            risk: risk,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
    }
}

private struct FixedCleaner: Cleaner {
    let id = "cache"
    let title = "Fixed"
    let dimension = ResourceDimension.disk
    let plannedGroupIDs: [String] = []
    let items: [CleanupItem]

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        ScanResult(items: items)
    }
}

private actor StopWatchCleaner: Cleaner {
    nonisolated let id = "cache"
    nonisolated let title = "Stop"
    nonisolated let dimension = ResourceDimension.disk
    nonisolated let plannedGroupIDs: [String] = []
    private var started = false

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        started = true
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .milliseconds(10))
            } catch {
                break
            }
        }
        return ScanResult(items: [])
    }

    func waitUntilStarted() async {
        while !started { await Task.yield() }
    }
}
