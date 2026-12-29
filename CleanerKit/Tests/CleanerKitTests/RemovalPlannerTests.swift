import Darwin
import XCTest
@testable import CleanerKit

final class RemovalPlannerTests: XCTestCase {
    private let volume = URL(fileURLWithPath: NSHomeDirectory())

    private func makeItem(
        id: String,
        path: URL? = URL(fileURLWithPath: "/tmp/soapido-plan/a"),
        reclaimableBytes: Int64? = 1000,
        risk: RiskTier = .on,
        method: RemovalMethod = .trash,
        reversibility: Reversibility = .trash,
        preconditions: [Precondition] = [],
        removalPaths: [URL] = [],
        isPartialMeasurement: Bool = false
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: "group",
            title: id,
            path: path,
            dimension: .disk,
            logicalBytes: 2000,
            reclaimableBytes: reclaimableBytes,
            evidence: .certain,
            risk: risk,
            method: method,
            reversibility: reversibility,
            warning: nil,
            preconditions: preconditions,
            removalPaths: removalPaths,
            isPartialMeasurement: isPartialMeasurement
        )
    }

    private func plan(_ items: [CleanupItem], selecting ids: Set<String>? = nil) -> RemovalPlan {
        RemovalPlanner.plan(
            items: items,
            selectedIDs: ids ?? Set(items.map(\.id)),
            volumeURL: volume
        )
    }

    private func entry(_ id: String, in plan: RemovalPlan) throws -> PlannedRemoval {
        try XCTUnwrap(plan.entries.first { $0.itemID == id }, "item missing from the plan: \(id)")
    }

    // MARK: - Choosing the method on the sheet rather than in Settings

    func testAPlanCanBeRebuiltForTheOtherMethod() throws {
        let item = makeItem(id: "a", method: .trash, reversibility: .trash)

        let permanent = RemovalPlanner.plan(
            items: [item],
            selectedIDs: ["a"],
            volumeURL: volume,
            using: .permanent
        )

        let entry = try XCTUnwrap(permanent.entries.first)
        XCTAssertEqual(entry.action, .delete)
        XCTAssertEqual(entry.reversibility, .none)
        XCTAssertTrue(permanent.deletesAnythingPermanently)
        XCTAssertFalse(permanent.movesAnythingToTheTrash)
    }

    func testAPermanentRowCanBeSentToTheTrashInstead() throws {
        let item = makeItem(id: "a", method: .permanent, reversibility: .none)

        let trashed = RemovalPlanner.plan(
            items: [item],
            selectedIDs: ["a"],
            volumeURL: volume,
            using: .trash
        )

        let entry = try XCTUnwrap(trashed.entries.first)
        XCTAssertEqual(entry.action, .trash)
        XCTAssertEqual(entry.reversibility, .trash)
    }

    func testTheChoiceOnlyReachesRowsThatAreFileRemovals() throws {
        let item = makeItem(id: "a", method: .signal(pid: 4_181, startTime: 1), reversibility: .none)

        let plan = RemovalPlanner.plan(
            items: [item],
            selectedIDs: ["a"],
            volumeURL: volume,
            using: .trash
        )

        XCTAssertNotEqual(plan.entries.first?.action, .trash)
    }

    // MARK: - What has to be typed out

    func testDeletingOutrightDoesNotOnItsOwnAskForTheWordToBeTyped() {
        let plan = RemovalPlanner.plan(
            items: [makeItem(id: "a", risk: .on, method: .permanent, reversibility: .none)],
            selectedIDs: ["a"],
            volumeURL: volume
        )

        XCTAssertFalse(plan.requiresTypedConfirmation)
    }

    func testALockedRowStillAsksForTheWordToBeTyped() {
        let plan = RemovalPlanner.plan(
            items: [makeItem(id: "a", risk: .locked, method: .trash)],
            selectedIDs: ["a"],
            volumeURL: volume
        )

        XCTAssertTrue(plan.requiresTypedConfirmation)
    }

    func testALockedPlanIsConfirmableOnlyOnceTheWordIsTyped() {
        let plan = plan([makeItem(id: "a", risk: .locked)])

        XCTAssertFalse(plan.isConfirmable(typed: ""))
        XCTAssertFalse(plan.isConfirmable(typed: "evet"))
        XCTAssertTrue(plan.isConfirmable(typed: L("plan.confirm_word")))
    }

    func testAnUnlockedPlanIsConfirmableWithoutTyping() {
        XCTAssertTrue(plan([makeItem(id: "a")]).isConfirmable(typed: ""))
    }

    func testAPlanWithNothingToRunIsNeverConfirmable() {
        let plan = plan([makeItem(id: "a", risk: .locked, method: .signal(pid: 1, startTime: 0))])

        XCTAssertTrue(plan.executable.isEmpty)
        XCTAssertFalse(plan.isConfirmable(typed: L("plan.confirm_word")))
    }

    func testOnlySelectedSelectableItemsEnterThePlan() {
        let items = [
            makeItem(id: "chosen"),
            makeItem(id: "unchosen"),
            makeItem(id: "note", risk: .info, method: .notRemovable(reason: "x")),
        ]

        let plan = plan(items, selecting: ["chosen", "note"])

        XCTAssertEqual(plan.entries.map(\.itemID), ["chosen"])
    }

    func testTrashIsThePlannedActionForATrashItem() throws {
        let plan = plan([makeItem(id: "a")])

        XCTAssertEqual(try entry("a", in: plan).action, .trash)
        XCTAssertTrue(plan.movesAnythingToTheTrash)
        XCTAssertFalse(plan.deletesAnythingPermanently)
    }

    func testAPermanentItemIsPlannedAsAPermanentDeletion() throws {
        let plan = plan([makeItem(id: "a", method: .permanent, reversibility: Reversibility.none)])

        XCTAssertEqual(try entry("a", in: plan).action, .delete)
        XCTAssertTrue(plan.deletesAnythingPermanently)
        XCTAssertFalse(plan.movesAnythingToTheTrash)
    }

    func testACommandItemIsPlannedAsSomethingToRun() throws {
        let plan = plan([makeItem(id: "sim", method: .command(RemovalCommand(executable: URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: ["simctl", "delete", "AAA"])))])

        let entry = try entry("sim", in: plan)
        guard case .run = entry.action else {
            return XCTFail("beklenen .run, gelen \(entry.action)")
        }
        XCTAssertTrue(entry.isExecutable)
        XCTAssertEqual(plan.executable.count, 1)
        XCTAssertTrue(plan.skipped.isEmpty)
        guard case .command(let command) = entry.calls.first?.call else {
            return XCTFail("the row does not carry its own command")
        }
        XCTAssertEqual(command.arguments, ["simctl", "delete", "AAA"])
    }

    func testTheSheetDoesNotPrintTheCommandItWillRun() throws {
        let plan = plan([makeItem(id: "sim", method: .command(RemovalCommand(
            executable: URL(fileURLWithPath: "/usr/bin/xcrun"),
            arguments: ["simctl", "--set", "/Users/someone/Library/Developer", "delete", "6A48DDFF"]
        )))])

        guard case .run(let label) = try entry("sim", in: plan).action else {
            return XCTFail("beklenen .run")
        }
        XCTAssertFalse(label.contains("xcrun"), label)
        XCTAssertFalse(label.contains("6A48DDFF"), label)
        XCTAssertFalse(label.contains("/Users/"), label)
    }

    func testASignalItemIsStillShownAsUnavailable() throws {
        let plan = plan([makeItem(id: "process", method: .signal(pid: 4242, startTime: 100))])

        guard case .unavailableInThisVersion = try entry("process", in: plan).action else {
            return XCTFail("the process row was treated as executable")
        }
        XCTAssertTrue(plan.executable.isEmpty)
    }

    func testADockerItemIsPlannedAsSomethingToRun() throws {
        let call = DockerCall(verb: .delete, path: "/images/sha256%3Aabc", label: "DELETE /images/abc")
        let plan = plan([makeItem(id: "image", method: .docker(call))])

        let entry = try entry("image", in: plan)
        guard case .run = entry.action else {
            return XCTFail("beklenen .run, gelen \(entry.action)")
        }
        XCTAssertEqual(entry.calls.map(\.call), [.docker(call)])
        XCTAssertEqual(plan.executable.count, 1)
        XCTAssertEqual(plan.pathCount, 1)
    }

    func testARowOfSeveralCallsCarriesEachAndCountsEachAsAStep() throws {
        let targets = ["a", "b", "c"].map { name in
            CallTarget(
                call: .docker(DockerCall(verb: .delete, path: "/volumes/\(name)", label: "DELETE /volumes/\(name)")),
                title: name,
                estimatedBytes: 10
            )
        }
        let plan = plan([
            makeItem(id: "volumes", path: nil, risk: .locked, method: .calls(targets), reversibility: .none),
            makeItem(id: "file"),
        ])

        let entry = try entry("volumes", in: plan)
        XCTAssertEqual(entry.action, .run(label: L("plan.action.run.docker")))
        XCTAssertEqual(entry.calls, targets)
        XCTAssertEqual(plan.pathCount, 4)
        XCTAssertTrue(plan.requiresTypedConfirmation)
    }

    func testABootedSimulatorIsBlockedByItsPrecondition() throws {
        let item = makeItem(
            id: "sim",
            method: .command(RemovalCommand(executable: URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: ["simctl", "delete", "AAA"])),
            preconditions: [Precondition(statement: "must be closed", isSatisfied: false)]
        )

        guard case .blocked(let reason) = try entry("sim", in: plan([item])).action else {
            return XCTFail("a booted simulator was treated as executable")
        }
        XCTAssertEqual(reason, "must be closed")
    }

    func testAnItemWithAnUnmetPreconditionIsBlockedNotExecuted() throws {
        let item = makeItem(
            id: "busy",
            preconditions: [Precondition(statement: "must be untouched", isSatisfied: false)]
        )

        let entry = try entry("busy", in: plan([item]))
        guard case .blocked = entry.action else {
            return XCTFail("beklenen .blocked, gelen \(entry.action)")
        }
        XCTAssertFalse(entry.isExecutable)
    }

    func testAnItemWithNoPathIsNeverExecutable() throws {
        let entry = try entry("empty", in: plan([makeItem(id: "empty", path: nil)]))

        guard case .notRemovable = entry.action else {
            return XCTFail("beklenen .notRemovable, gelen \(entry.action)")
        }
    }

    func testMultiPathItemCarriesEveryRemovalPathAndFeedsThePathCount() throws {
        let paths = (1...3).map { URL(fileURLWithPath: "/tmp/soapido-plan/\($0)") }
        let plan = plan([
            makeItem(id: "many", removalPaths: paths),
            makeItem(id: "one"),
        ])

        XCTAssertEqual(try entry("many", in: plan).paths, paths)
        XCTAssertEqual(plan.pathCount, 4)
    }

    func testEstimateSkipsUnknownSizesAndCountsThem() {
        let plan = plan([
            makeItem(id: "known", reclaimableBytes: 5_000),
            makeItem(id: "unknown", reclaimableBytes: nil),
        ])

        XCTAssertEqual(plan.estimatedBytes.bytes, 5_000)
        XCTAssertEqual(plan.unknownEstimateCount, 1)
    }

    func testWillExecuteAgreesWithThePlanItWouldProduce() {
        let cases = [
            makeItem(id: "trash"),
            makeItem(id: "permanent", method: .permanent),
            makeItem(id: "command", method: .command(RemovalCommand(executable: URL(fileURLWithPath: "/usr/bin/xcrun"), arguments: ["simctl", "delete", "AAA"]))),
            makeItem(id: "signal", method: .signal(pid: 1, startTime: 0)),
            makeItem(
                id: "docker",
                method: .docker(DockerCall(verb: .post, path: "/build/prune", label: "POST /build/prune"))
            ),
            makeItem(
                id: "calls",
                method: .calls([
                    CallTarget(
                        call: .docker(DockerCall(verb: .delete, path: "/volumes/a", label: "DELETE /volumes/a")),
                        title: "a",
                        estimatedBytes: 10
                    )
                ])
            ),
            makeItem(id: "no-calls", method: .calls([])),
            makeItem(id: "note", risk: .info, method: .notRemovable(reason: "x")),
            makeItem(id: "pathless", path: nil),
            makeItem(
                id: "blocked",
                preconditions: [Precondition(statement: "must be closed", isSatisfied: false)]
            ),
        ]

        let executable = Set(plan(cases).executable.map(\.itemID))

        for item in cases {
            XCTAssertEqual(
                RemovalPlanner.willExecute(item),
                executable.contains(item.id),
                "the two answers differ: \(item.id)"
            )
        }
        XCTAssertEqual(executable, ["trash", "permanent", "command", "docker", "calls"])
    }

    func testEstimateExcludesEntriesThatWillNotRun() {
        let plan = plan([
            makeItem(id: "runs", reclaimableBytes: 1_000),
            makeItem(
                id: "runtime",
                reclaimableBytes: 8_000_000_000,
                method: .signal(pid: 1, startTime: 0)
            ),
        ])

        XCTAssertEqual(plan.estimatedBytes.bytes, 1_000)
        XCTAssertEqual(plan.skippedEstimatedBytes.bytes, 8_000_000_000)
    }

    func testAPartialMeasurementTravelsToThePlanAndItsTotal() throws {
        let plan = plan([
            makeItem(id: "short", reclaimableBytes: 40_000, isPartialMeasurement: true),
            makeItem(id: "whole", reclaimableBytes: 1_000),
        ])

        XCTAssertTrue(try entry("short", in: plan).isPartialMeasurement)
        XCTAssertFalse(try entry("whole", in: plan).isPartialMeasurement)
        XCTAssertEqual(plan.estimatedBytes, EstimateTotal(bytes: 41_000, isLowerBound: true))
    }

    func testAPartialRowThatWillNotRunLeavesTheHeadlineExact() {
        let plan = plan([
            makeItem(id: "runs", reclaimableBytes: 1_000),
            makeItem(
                id: "runtime",
                reclaimableBytes: 8_000,
                method: .signal(pid: 1, startTime: 0),
                isPartialMeasurement: true
            ),
        ])

        XCTAssertEqual(plan.estimatedBytes, EstimateTotal(bytes: 1_000, isLowerBound: false))
        XCTAssertEqual(plan.skippedEstimatedBytes, EstimateTotal(bytes: 8_000, isLowerBound: true))
    }

    func testAnIrreversibleEntryIsCountedButDoesNotOnItsOwnAskForTyping() {
        let reversible = plan([makeItem(id: "cache")])
        let irreversible = plan([makeItem(id: "archives", reversibility: Reversibility.none)])

        XCTAssertFalse(reversible.requiresTypedConfirmation)
        XCTAssertEqual(irreversible.irreversibleCount, 1)
        XCTAssertFalse(irreversible.requiresTypedConfirmation)
    }

    func testALockedEntryAsksForTheTypedConfirmationEvenOnItsWayToTheTrash() {
        let plan = plan([makeItem(id: "backup", risk: .locked, reversibility: .trash)])

        XCTAssertEqual(plan.irreversibleCount, 0)
        XCTAssertEqual(plan.lockedCount, 1)
        XCTAssertTrue(plan.requiresTypedConfirmation)
    }

    func testALockedEntryThatCannotRunAsksForNothing() {
        let plan = plan([makeItem(
            id: "backup",
            risk: .locked,
            method: .signal(pid: 1, startTime: 0)
        )])

        XCTAssertEqual(plan.lockedCount, 0)
        XCTAssertFalse(plan.requiresTypedConfirmation)
    }

    func testAnIrreversibleEntryThatCannotRunDoesNotAskForConfirmation() {
        let plan = plan([
            makeItem(
                id: "device",
                method: .signal(pid: 1, startTime: 0),
                reversibility: Reversibility.none
            )
        ])

        XCTAssertFalse(plan.requiresTypedConfirmation)
    }
}
