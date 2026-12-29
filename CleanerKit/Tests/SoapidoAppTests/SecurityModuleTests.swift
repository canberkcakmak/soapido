import CleanerKit
import XCTest
@testable import SoapidoApp

private actor SecurityStubCleaner: Cleaner {
    nonisolated let id: String
    nonisolated let title = "Security"
    nonisolated let dimension = ResourceDimension.security

    private let items: [CleanupItem]
    private let counts: [ScanCount]

    init(id: String = "security", items: [CleanupItem], counts: [ScanCount] = []) {
        self.id = id
        self.items = items
        self.counts = counts
    }

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        ScanResult(items: items, counts: counts)
    }
}

@MainActor
final class SecurityModuleTests: XCTestCase {
    private static func row(id: String, group: String = SecurityGroup.applications) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: group,
            title: id,
            path: URL(fileURLWithPath: "/Applications/\(id).app"),
            dimension: .security,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: "reason"),
            reversibility: .full,
            warning: "warning",
            preconditions: []
        )
    }

    private static let counts = [
        ScanCount(id: SecurityCount.examined, value: 57),
        ScanCount(id: SecurityCount.unvouched, value: 3),
        ScanCount(id: SecurityCount.flagged, value: 4),
        ScanCount(id: SecurityCount.recent, value: 2),
    ]

    // MARK: - Wiring

    func testTheModuleIsBuiltUnderTheIdentifierTheScreenSelectsBy() {
        XCTAssertEqual(ScanModule.security.rawValue, SecurityCleaner().id)
        XCTAssertEqual(ScanModule(rawValue: "security"), .security)
    }

    func testTheFactoryBuildsASecurityCleanerWhenTheModuleIsOn() {
        let preferences = Preferences(defaults: InMemoryDefaults())

        XCTAssertTrue(CleanerModules.production(for: preferences).map(\.id).contains("security"))
    }

    func testTurningTheModuleOffLeavesItOutOfTheScan() {
        let preferences = Preferences(defaults: InMemoryDefaults())
        preferences.setEnabled(false, for: .security)

        XCTAssertFalse(CleanerModules.production(for: preferences).map(\.id).contains("security"))
    }

    // MARK: - The headline may not mix counts with bytes

    func testTheDiskHeadlineNeverSeesASecurityRow() async {
        let store = CleanerStore(cleaners: [SecurityStubCleaner(items: [Self.row(id: "a")])])
        await store.refresh()

        XCTAssertEqual(store.selectedBytes(inDimension: .disk), .zero)
        XCTAssertEqual(store.unselectedBytes(inDimension: .disk), .zero)
        XCTAssertEqual(store.selectedCount(inDimension: .disk), 0)
        XCTAssertEqual(store.modules(in: .security).count, 1)
    }

    func testASecurityRowIsNeverSelected() async {
        let store = CleanerStore(cleaners: [SecurityStubCleaner(items: [Self.row(id: "a")])])
        await store.refresh()

        XCTAssertEqual(store.selectedItemIDs, [])
        XCTAssertFalse(store.canSelect(Self.row(id: "a")))
        store.toggle(Self.row(id: "a"))
        XCTAssertEqual(store.selectedItemIDs, [])
    }

    // MARK: - The figures

    func testTheSummaryPrintsWhatTheScanCountedRatherThanTheRows() async throws {
        let store = CleanerStore(cleaners: [
            SecurityStubCleaner(items: [Self.row(id: "a")], counts: Self.counts),
        ])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        let summary = store.securitySummary(in: module)
        XCTAssertEqual(summary.examined, 57)
        XCTAssertEqual(summary.unvouched, 3)
        XCTAssertEqual(summary.flagged, 4)
        XCTAssertEqual(summary.recent, 2)
        XCTAssertEqual(module.displayedItemCount, 1)
    }

    func testTheStripIsCountsAndNeverBytes() async throws {
        let store = CleanerStore(cleaners: [
            SecurityStubCleaner(items: [Self.row(id: "a")], counts: Self.counts),
        ])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        guard case .counts(let summary) = store.summary(of: module) else {
            return XCTFail("a counting module printed bytes")
        }
        XCTAssertEqual(
            summary.figures.map(\.id),
            ["examined", "unvouched", "flagged", "recent"]
        )
        XCTAssertEqual(summary.figures.map(\.value), [57, 3, 4, 2])
        XCTAssertEqual(summary.figures.filter(\.isAccented).map(\.id), ["flagged"])
        XCTAssertFalse(summary.caption.isEmpty)
    }

    func testAnotherEvidenceModulePrintsNoBorrowedCounts() async throws {
        let store = CleanerStore(cleaners: [
            SecurityStubCleaner(id: ScanModule.aiPermissions.id, items: [Self.row(id: "a")]),
        ])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertEqual(store.summary(of: module), .none)
    }

    func testAModuleThatHasNotAnsweredPrintsNoFigures() {
        let store = CleanerStore(cleaners: [])
        let module = CleanerStore.Module(
            id: "security",
            title: "Security",
            symbolName: "shield.lefthalf.filled",
            dimension: .security
        )

        XCTAssertEqual(store.summary(of: module), .notMeasured)
    }

    func testEachCountingDimensionCarriesItsOwnSentence() async throws {
        let store = CleanerStore(cleaners: [
            SecurityStubCleaner(items: [Self.row(id: "a")], counts: Self.counts),
        ])
        await store.refresh()
        let security = try XCTUnwrap(store.modules.first)
        let startup = CleanerStore.Module(
            id: "startup",
            title: "Startup",
            symbolName: "powerplug",
            dimension: .startup
        )

        XCTAssertNotEqual(
            store.countSummary(of: security).caption,
            store.countSummary(of: startup).caption
        )
    }
}
