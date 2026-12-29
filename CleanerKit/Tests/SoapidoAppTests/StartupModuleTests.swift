import CleanerKit
import XCTest
@testable import SoapidoApp

private final class StubStartupSwitch: StartupSwitching, @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [(isOn: Bool, label: String, domain: LaunchdDomain)] = []
    private let answer: Result<LaunchdSwitchState, StartupSwitchError>

    init(answer: Result<LaunchdSwitchState, StartupSwitchError>) { self.answer = answer }

    var calls: [(isOn: Bool, label: String, domain: LaunchdDomain)] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func setOn(_ isOn: Bool, label: String, domain: LaunchdDomain) throws -> LaunchdSwitchState {
        lock.lock()
        requests.append((isOn, label, domain))
        lock.unlock()
        return try answer.get()
    }
}

private actor StartupStubCleaner: Cleaner {
    nonisolated let id = "startup"
    nonisolated let title = "Startup"
    nonisolated let dimension = ResourceDimension.startup

    private let items: [CleanupItem]

    init(items: [CleanupItem]) { self.items = items }

    func probe() async -> Availability { .available }

    func scan(reporting: @escaping @Sendable (ScanProgress) -> Void) async -> ScanResult {
        ScanResult(items: items)
    }
}

final class StartupModuleTests: XCTestCase {
    private static func switchable(
        id: String,
        label: String,
        isOn: Bool = true,
        risk: RiskTier = .off
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: StartupGroup.session,
            title: label,
            path: nil,
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: risk,
            method: .startupSwitch(label: label, domain: .gui, isOn: isOn),
            reversibility: .full,
            warning: "warning",
            preconditions: []
        )
    }

    private static func note(id: String) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: StartupGroup.notes,
            title: "note",
            path: nil,
            dimension: .startup,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: .info,
            method: .notRemovable(reason: "reason"),
            reversibility: .full,
            warning: nil,
            preconditions: []
        )
    }

    // MARK: - Wiring

    func testTheModuleIsBuiltUnderTheIdentifierTheScreenSelectsBy() {
        XCTAssertEqual(ScanModule.startup.rawValue, StartupCleaner().id)
        XCTAssertEqual(ScanModule(rawValue: "startup"), .startup)
    }

    @MainActor
    func testTheFactoryBuildsAStartupCleanerWhenTheModuleIsOn() {
        let preferences = Preferences(defaults: InMemoryDefaults())

        let ids = CleanerModules.production(for: preferences).map(\.id)

        XCTAssertTrue(ids.contains("startup"))
    }

    @MainActor
    func testTurningTheModuleOffLeavesItOutOfTheScan() {
        let preferences = Preferences(defaults: InMemoryDefaults())
        preferences.setEnabled(false, for: .startup)

        XCTAssertFalse(CleanerModules.production(for: preferences).map(\.id).contains("startup"))
    }

    // MARK: - The headline may not mix counts with bytes

    @MainActor
    func testTheDiskHeadlineNeverSeesAStartupRow() async {
        let store = CleanerStore(cleaners: [
            StartupStubCleaner(items: [Self.switchable(id: "a", label: "com.example.a")])
        ])
        await store.refresh()

        XCTAssertEqual(store.selectedBytes(inDimension: .disk), .zero)
        XCTAssertEqual(store.unselectedBytes(inDimension: .disk), .zero)
        XCTAssertEqual(store.selectedCount(inDimension: .disk), 0)
        XCTAssertEqual(store.modules(in: .startup).count, 1)
    }

    @MainActor
    func testAStartupRowIsNeverSelected() async {
        let store = CleanerStore(cleaners: [
            StartupStubCleaner(items: [Self.switchable(id: "a", label: "com.example.a")])
        ])
        await store.refresh()

        XCTAssertEqual(store.selectedItemIDs, [])
        XCTAssertFalse(store.canSelect(Self.switchable(id: "a", label: "com.example.a")))
    }

    // MARK: - The switch

    @MainActor
    func testTheControlCarriesTheLabelAndDomainOffTheRow() {
        let store = CleanerStore(cleaners: [])
        let item = Self.switchable(id: "a", label: "com.example.a")

        let control = store.startupControl(of: item)

        XCTAssertEqual(control?.label, "com.example.a")
        XCTAssertEqual(control?.domain, .gui)
        XCTAssertEqual(control?.isOn, true)
        XCTAssertNil(store.startupControl(of: Self.note(id: "n")))
    }

    @MainActor
    func testSwitchingOffAsksLaunchdForExactlyThatLabel() async {
        let control = StubStartupSwitch(answer: .success(.disabled))
        let item = Self.switchable(id: "a", label: "com.example.a")
        let store = CleanerStore(cleaners: [], startupSwitch: control)

        store.setStartupOn(false, for: item)
        await Self.settle(store)

        XCTAssertEqual(control.calls.count, 1)
        XCTAssertEqual(control.calls[0].isOn, false)
        XCTAssertEqual(control.calls[0].label, "com.example.a")
        XCTAssertEqual(control.calls[0].domain, .gui)
        XCTAssertEqual(store.startupControl(of: item)?.isOn, false)
    }

    @MainActor
    func testTheRowShowsWhatLaunchdAnsweredRatherThanWhatWasAskedFor() async {
        let control = StubStartupSwitch(answer: .success(.enabled))
        let item = Self.switchable(id: "a", label: "com.example.a")
        let store = CleanerStore(cleaners: [], startupSwitch: control)

        store.setStartupOn(false, for: item)
        await Self.settle(store)

        XCTAssertEqual(store.startupControl(of: item)?.isOn, true)
    }

    @MainActor
    func testAFailedSwitchIsShownOnTheRowAndChangesNothing() async {
        let control = StubStartupSwitch(answer: .failure(.administratorRequired))
        let item = Self.switchable(id: "a", label: "com.example.a")
        let store = CleanerStore(cleaners: [], startupSwitch: control)

        store.setStartupOn(false, for: item)
        await Self.settle(store)

        XCTAssertNotNil(store.startupError(for: item))
        XCTAssertEqual(store.startupControl(of: item)?.isOn, true)
    }

    @MainActor
    func testARescanDropsTheReadingTakenAfterASwitch() async {
        let control = StubStartupSwitch(answer: .success(.disabled))
        let item = Self.switchable(id: "a", label: "com.example.a")
        let store = CleanerStore(cleaners: [StartupStubCleaner(items: [item])], startupSwitch: control)
        await store.refresh()

        store.setStartupOn(false, for: item)
        await Self.settle(store)
        XCTAssertEqual(store.startupControl(of: item)?.isOn, false)

        await store.refresh()

        XCTAssertEqual(store.startupControl(of: item)?.isOn, true)
        XCTAssertNil(store.startupError(for: item))
    }

    @MainActor
    func testTwoRowsForOneLabelFollowTheSameSwitch() async {
        let control = StubStartupSwitch(answer: .success(.disabled))
        let first = Self.switchable(id: "user-copy", label: "com.adobe.ccxprocess")
        let second = Self.switchable(id: "library-copy", label: "com.adobe.ccxprocess")
        let store = CleanerStore(cleaners: [], startupSwitch: control)

        store.setStartupOn(false, for: first)
        await Self.settle(store)

        XCTAssertEqual(store.startupControl(of: first)?.isOn, false)
        XCTAssertEqual(store.startupControl(of: second)?.isOn, false)
    }

    @MainActor
    func testAnAppleLabelSwitchedBackOnCannotBeSwitchedOffAgain() async {
        let control = StubStartupSwitch(answer: .success(.enabled))
        let item = Self.switchable(id: "a", label: "com.apple.Siri.agent", isOn: false)
        let store = CleanerStore(cleaners: [], startupSwitch: control)

        XCTAssertEqual(store.startupControl(of: item)?.canSwitchOff, false)

        store.setStartupOn(true, for: item)
        await Self.settle(store)
        XCTAssertEqual(store.startupControl(of: item)?.isOn, true)

        store.setStartupOn(false, for: item)
        await Self.settle(store)

        XCTAssertEqual(control.calls.map(\.isOn), [true])
        XCTAssertEqual(store.startupControl(of: item)?.isOn, true)
    }

    @MainActor
    func testAnyoneElsesLabelKeepsBothDirections() async {
        let control = StubStartupSwitch(answer: .success(.disabled))
        let item = Self.switchable(id: "a", label: "com.example.a")
        let store = CleanerStore(cleaners: [], startupSwitch: control)

        XCTAssertEqual(store.startupControl(of: item)?.canSwitchOff, true)

        store.setStartupOn(false, for: item)
        await Self.settle(store)

        XCTAssertEqual(control.calls.map(\.isOn), [false])
    }

    // MARK: - The summary

    @MainActor
    func testTheSummaryCountsEveryRowTheModulePutOnScreen() async throws {
        let store = CleanerStore(cleaners: [
            StartupStubCleaner(items: [
                Self.switchable(id: "a", label: "com.example.a", isOn: true),
                Self.switchable(id: "b", label: "com.example.b", isOn: false),
                Self.switchable(id: "c", label: "com.example.c", risk: .locked),
                Self.note(id: "n"),
            ])
        ])
        await store.refresh()

        let module = try XCTUnwrap(store.modules.first)
        let summary = store.startupSummary(in: module)

        XCTAssertEqual(summary.listed, 4)
        XCTAssertEqual(summary.listed, module.displayedItemCount)
        XCTAssertEqual(summary.switchable, 3)
        XCTAssertEqual(summary.switchedOff, 1)
    }

    @MainActor
    func testTheSummaryFollowsASwitchWithoutWaitingForARescan() async throws {
        let control = StubStartupSwitch(answer: .success(.disabled))
        let item = Self.switchable(id: "a", label: "com.example.a")
        let store = CleanerStore(cleaners: [StartupStubCleaner(items: [item])], startupSwitch: control)
        await store.refresh()
        let module = try XCTUnwrap(store.modules.first)

        XCTAssertEqual(store.startupSummary(in: module).switchedOff, 0)

        store.setStartupOn(false, for: item)
        await Self.settle(store)

        XCTAssertEqual(store.startupSummary(in: module).switchedOff, 1)
    }

    @MainActor
    private static func settle(_ store: CleanerStore) async {
        for _ in 0..<200 {
            if store.busyStartupIDs.isEmpty && !store.startupStates.isEmpty { return }
            if store.busyStartupIDs.isEmpty && !store.startupErrors.isEmpty { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
    }
}
