import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class ApplicationColumnTests: XCTestCase {
    private func row(
        _ id: String,
        risk: RiskTier = .info,
        method: RemovalMethod = .notRemovable(reason: "nothing to move")
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: nil,
            title: id,
            path: nil,
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: nil,
            evidence: .certain,
            risk: risk,
            method: method,
            reversibility: .none,
            warning: "\(id) says why",
            preconditions: []
        )
    }

    private func group(_ id: String, _ items: [CleanupItem]) -> CleanerStore.Group {
        CleanerStore.Group(
            id: id,
            moduleID: "uninstaller",
            title: id,
            items: items,
            totalBytes: items.estimateTotal,
            selectedBytes: [CleanupItem]().estimateTotal
        )
    }

    private func module(state: ModuleState = .ready) -> CleanerStore.Module {
        var module = CleanerStore.Module(
            id: "uninstaller",
            title: "Uninstaller",
            symbolName: "xmark.app",
            dimension: .disk
        )
        module.state = state
        return module
    }

    private let goneNote = "uninstall.bundle.gone.notes"
    private let privacyNote = "uninstall.tcc.gone.notes"

    func testAGoneApplicationWithOnlyNotesHasNothingToRemoveAndSaysWhy() {
        let column = ApplicationColumn.make(module: module(), groups: [
            group(UninstallGroup.application, [row(goneNote)]),
            group(UninstallGroup.system, [row(privacyNote)]),
            group(UninstallGroup.notes, [row(ApplicationColumn.cachesNoteID), row("uninstall.note.swept")]),
        ])

        guard case .nothingRemovable(let notes, let hasLeftovers) = column else {
            return XCTFail("expected nothing removable, got \(column)")
        }
        XCTAssertEqual(notes.map(\.id), [goneNote, privacyNote, ApplicationColumn.cachesNoteID])
        XCTAssertFalse(hasLeftovers)
    }

    func testLeftoversElsewhereAreOfferedAsTheNextPlaceToLook() {
        let column = ApplicationColumn.make(module: module(), groups: [
            group(UninstallGroup.application, [row(goneNote)]),
            group(UninstallGroup.leftovers, [row("leftover", risk: .off, method: .trash)]),
        ])

        guard case .nothingRemovable(_, let hasLeftovers) = column else {
            return XCTFail("expected nothing removable, got \(column)")
        }
        XCTAssertTrue(hasLeftovers)
    }

    func testOneRowThatCanBeTickedKeepsTheGroups() {
        let column = ApplicationColumn.make(module: module(), groups: [
            group(UninstallGroup.application, [row(goneNote), row("cache", risk: .on, method: .trash)]),
            group(UninstallGroup.leftovers, [row("leftover", risk: .off, method: .trash)]),
        ])

        guard case .rows(let groups, _) = column else {
            return XCTFail("expected rows, got \(column)")
        }
        XCTAssertEqual(groups.map(\.id), [UninstallGroup.application])
    }

    func testAGroupOfOnlyNotesBesideRemovableRowsIsStatedAsNotes() {
        let column = ApplicationColumn.make(module: module(), groups: [
            group(UninstallGroup.application, [row(goneNote), row("cache", risk: .on, method: .trash)]),
            group(UninstallGroup.system, [row(privacyNote)]),
            group(UninstallGroup.notes, [row(ApplicationColumn.cachesNoteID)]),
        ])

        guard case .rows(let groups, let notes) = column else {
            return XCTFail("expected rows, got \(column)")
        }
        XCTAssertEqual(groups.map(\.id), [UninstallGroup.application])
        XCTAssertEqual(notes.map(\.id), [privacyNote, ApplicationColumn.cachesNoteID])
    }

    func testALockedRowKeepsTheGroups() {
        let column = ApplicationColumn.make(module: module(), groups: [
            group(UninstallGroup.application, [row("data", risk: .locked, method: .trash)]),
        ])

        guard case .rows = column else {
            return XCTFail("expected rows, got \(column)")
        }
    }

    func testAModuleStillBeingReadIsMeasuring() {
        guard case .measuring = ApplicationColumn.make(module: module(state: .scanning), groups: []) else {
            return XCTFail("expected measuring")
        }
        guard case .measuring = ApplicationColumn.make(module: nil, groups: []) else {
            return XCTFail("expected measuring")
        }
    }

    func testTheNotesGroupHasTheInformationSymbol() {
        XCTAssertEqual(GroupSymbol.name(for: UninstallGroup.notes), "info.circle")
    }
}
