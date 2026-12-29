import CleanerKit
import XCTest
@testable import SoapidoApp

private actor SectionStubCleaner: Cleaner {
    nonisolated let id: String
    nonisolated let title = "Module"
    nonisolated let dimension: ResourceDimension

    private let items: [CleanupItem]

    init(id: String, dimension: ResourceDimension, items: [CleanupItem]) {
        self.id = id
        self.dimension = dimension
        self.items = items
    }

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        ScanResult(items: items)
    }
}

@MainActor
final class AppTabTests: XCTestCase {
    func testEveryModuleBelongsToExactlyOneTab() {
        let listed = AppTab.allCases.flatMap(\.modules)

        XCTAssertEqual(Set(listed), Set(ScanModule.allCases))
        XCTAssertEqual(listed.count, ScanModule.allCases.count)
    }

    func testEveryScanningTabHasModules() {
        for tab in AppTab.allCases where ![.overview, .network, .maintenance].contains(tab) {
            XCTAssertFalse(tab.modules.isEmpty, tab.rawValue)
        }
        XCTAssertTrue(AppTab.overview.modules.isEmpty)
        XCTAssertTrue(AppTab.maintenance.modules.isEmpty)
        XCTAssertTrue(AppTab.network.modules.isEmpty)
    }

    func testAModuleIsFoundInTheTabThatListsIt() {
        for tab in AppTab.allCases {
            for module in tab.modules {
                XCTAssertEqual(AppTab.tab(of: module.id), tab, module.id)
            }
        }
    }

    func testTheCleanupTabHoldsOnlyModulesThatFreeDiskSpace() async {
        let store = CleanerStore(cleaners: AppTab.cleanup.modules.map {
            SectionStubCleaner(id: $0.rawValue, dimension: .disk, items: [])
        })
        await store.refresh()

        for module in store.modules(in: .cleanup) {
            XCTAssertEqual(module.dimension, .disk, module.id)
            XCTAssertTrue(module.removesAnything, module.id)
        }
    }

    func testATabKeepsItsOwnOrder() async {
        let store = CleanerStore(cleaners: AppTab.applications.modules.reversed().map {
            SectionStubCleaner(id: $0.rawValue, dimension: .disk, items: [])
        })
        await store.refresh()

        XCTAssertEqual(store.modules(in: .applications).map(\.id), AppTab.applications.moduleIDs)
    }

    func testEveryTabHasItsOwnSymbol() {
        let symbols = AppTab.allCases.map(\.symbolName)
        XCTAssertEqual(Set(symbols).count, symbols.count)
    }

    func testAModuleThatRemovesNothingAddsNoBytesToAnyTotal() async throws {
        let store = CleanerStore(cleaners: [
            SectionStubCleaner(
                id: ScanModule.diskMap.rawValue,
                dimension: .disk,
                items: [Self.mapRow()]
            )
        ])
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertFalse(module.removesAnything)
        XCTAssertEqual(store.estimatedBytes(in: module).bytes, 0)
        XCTAssertEqual(store.unselectedBytes(inDimension: .disk).bytes, 0)
        XCTAssertEqual(store.unavailableBytes(inDimension: .disk).bytes, 0)
    }

    func testALandedTabSaysWhenItWasRead() async {
        let store = CleanerStore(cleaners: AppTab.memory.modules.map {
            SectionStubCleaner(id: $0.rawValue, dimension: .memory, items: [])
        })
        XCTAssertEqual(store.activity(of: store.modules(in: AppTab.memory)), .notScannedYet)

        await store.refresh()

        guard case .measured = store.activity(of: store.modules(in: AppTab.memory)) else {
            return XCTFail("expected a reading time")
        }
    }

    private static func mapRow() -> CleanupItem {
        CleanupItem(
            id: "map.root.home",
            groupID: DiskMapGroup.roots,
            title: "Home folder",
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: "reads only"),
            reversibility: .none,
            warning: nil,
            preconditions: []
        )
    }
}
