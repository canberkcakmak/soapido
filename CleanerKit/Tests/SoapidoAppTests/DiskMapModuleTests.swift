import CleanerKit
import XCTest
@testable import SoapidoApp

@MainActor
final class DiskMapHandoverTests: XCTestCase {
    private func item(
        id: String,
        path: String,
        risk: RiskTier = .on,
        groupID: String? = CacheGroup.xcode
    ) -> CleanupItem {
        CleanupItem(
            id: id,
            groupID: groupID,
            title: id,
            path: URL(fileURLWithPath: path),
            dimension: .disk,
            logicalBytes: 0,
            reclaimableBytes: 100,
            evidence: .certain,
            risk: risk,
            method: .trash,
            reversibility: .trash,
            warning: nil,
            preconditions: []
        )
    }

    private func module(
        id: String,
        items: [CleanupItem]
    ) -> CleanerStore.Module {
        var module = CleanerStore.Module(
            id: id,
            title: id,
            symbolName: "folder",
            dimension: .disk
        )
        module.items = items
        module.state = .ready
        return module
    }

    private func owner(of path: String, in modules: [CleanerStore.Module]) -> DiskMapHandover? {
        DiskMapHandover.owner(of: URL(fileURLWithPath: path), in: modules)
    }

    func testTheRowThatIsThisPathWins() {
        let modules = [
            module(id: "cache", items: [
                item(id: "parent", path: "/tmp/a"),
                item(id: "exact", path: "/tmp/a/b"),
            ])
        ]

        XCTAssertEqual(owner(of: "/tmp/a/b", in: modules)?.itemID, "exact")
    }

    func testTheInnermostRowThatContainsThePathWins() {
        let modules = [
            module(id: "cache", items: [
                item(id: "far", path: "/tmp"),
                item(id: "near", path: "/tmp/a/b"),
            ])
        ]

        XCTAssertEqual(owner(of: "/tmp/a/b/c/d", in: modules)?.itemID, "near")
    }

    func testARowInsideTheSelectionIsOfferedOnlyWhenNothingCoversIt() {
        let inside = [module(id: "cache", items: [item(id: "inside", path: "/tmp/a/b/c")])]
        XCTAssertEqual(owner(of: "/tmp/a/b", in: inside)?.itemID, "inside")

        let both = [
            module(id: "cache", items: [
                item(id: "inside", path: "/tmp/a/b/c"),
                item(id: "covering", path: "/tmp/a"),
            ])
        ]
        XCTAssertEqual(owner(of: "/tmp/a/b", in: both)?.itemID, "covering")
    }

    func testAnExplanationIsNotAnOffer() {
        let modules = [
            module(id: "cache", items: [item(id: "note", path: "/tmp/a/b", risk: .info)])
        ]

        XCTAssertNil(owner(of: "/tmp/a/b", in: modules))
    }

    func testTheMapIsNeverItsOwnOwner() {
        let modules = [
            module(
                id: DiskMapCleaner.moduleID,
                items: [item(id: "map.root", path: "/tmp/a/b", risk: .on)]
            )
        ]

        XCTAssertNil(owner(of: "/tmp/a/b", in: modules))
    }

    func testNothingIsOfferedForAPathNoModuleTouches() {
        let modules = [module(id: "cache", items: [item(id: "elsewhere", path: "/tmp/z")])]

        XCTAssertNil(owner(of: "/tmp/a", in: modules))
    }

    func testANeighbourWithASimilarNameIsNotAnOffer() {
        let modules = [module(id: "cache", items: [item(id: "neighbour", path: "/tmp/ab")])]

        XCTAssertNil(owner(of: "/tmp/a", in: modules))
    }

    func testTheHandoverCarriesTheHeadingTheRowSitsUnder() {
        let modules = [
            module(id: "cache", items: [
                item(id: "exact", path: "/tmp/a", groupID: CacheGroup.simulator)
            ])
        ]

        let handover = owner(of: "/tmp/a", in: modules)
        XCTAssertEqual(handover?.moduleID, "cache")
        XCTAssertEqual(handover?.groupID, CacheGroup.simulator)
    }
}

@MainActor
final class DiskMapModelTests: XCTestCase {
    private let home = URL(fileURLWithPath: "/tmp/soapido-map-model")

    private func node(_ name: String, _ children: [DiskMapNode] = []) -> DiskMapNode {
        DiskMapNode(
            url: home.appendingPathComponent(name),
            name: name,
            allocatedBytes: 1_000,
            kind: .directory,
            children: children
        )
    }

    func testOneClickWalksIntoAFolderAndPicksAFile() {
        let survey = DiskMapSurvey()
        let model = model(survey: survey)
        let folder = node("Library", [node("Caches")])
        let file = DiskMapNode(
            url: home.appendingPathComponent("big.zip"),
            name: "big.zip",
            allocatedBytes: 2_000,
            kind: .file,
            children: []
        )
        publish(survey, children: [folder, file])
        model.read()

        model.open(folder)
        XCTAssertEqual(model.focus, ["Library"])
        XCTAssertNil(model.selectedID)

        model.jump(toDepth: 0)
        model.open(file)
        XCTAssertEqual(model.focus, [])
        XCTAssertEqual(model.selectedID, file.id)
    }

    private func model(roots: [DiskMapRoot]? = nil, survey: DiskMapSurvey = DiskMapSurvey()) -> DiskMapModel {
        DiskMapModel(
            survey: survey,
            homeDirectory: home,
            roots: roots ?? [DiskMapRoot(url: home, name: "home", kind: .home)]
        )
    }

    private func publish(_ survey: DiskMapSurvey, children: [DiskMapNode]) {
        survey.finish(
            DiskMapTree(
                root: DiskMapNode(
                    url: home,
                    name: "home",
                    allocatedBytes: 4_000,
                    kind: .directory,
                    children: children
                ),
                rootURL: home,
                isComplete: true
            )
        )
    }

    func testEnteringAndBackingOutWalkTheSamePath() throws {
        let survey = DiskMapSurvey()
        publish(survey, children: [node("Library", [node("Caches")])])
        let model = model(survey: survey)
        model.read()

        model.enter(try XCTUnwrap(model.focused?.node.child(named: "Library")))
        XCTAssertEqual(model.focus, ["Library"])
        XCTAssertEqual(model.focused?.node.name, "Library")

        model.jump(toDepth: 0)
        XCTAssertEqual(model.focus, [])
        XCTAssertEqual(model.focused?.node.name, "home")
    }

    func testSelectingTheSameSliceTwiceLetsItGo() throws {
        let survey = DiskMapSurvey()
        publish(survey, children: [node("Library")])
        let model = model(survey: survey)
        model.read()
        let library = try XCTUnwrap(model.focused?.node.child(named: "Library"))

        model.select(library)
        XCTAssertEqual(model.selectedNode?.name, "Library")

        model.select(library)
        XCTAssertNil(model.selectedNode)
    }

    func testOpeningTheScreenNeverStartsAWalkOfAGatedFolder() {
        let documents = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents")
        let model = model(
            roots: [DiskMapRoot(url: documents, name: "Documents", kind: .personalFolder)]
        )

        XCTAssertFalse(model.startsOnAppearing(entersProtectedFolders: false))
        XCTAssertTrue(model.startsOnAppearing(entersProtectedFolders: true))
    }

    func testOpeningTheScreenMapsAFolderThatNeedsNoPermission() {
        XCTAssertTrue(model().startsOnAppearing(entersProtectedFolders: false))
    }

    func testARootThatIsAlreadyMappedIsNotWalkedAgainOnAppearing() {
        let survey = DiskMapSurvey()
        publish(survey, children: [node("Library")])
        let model = model(survey: survey)
        model.read()

        XCTAssertNotNil(model.tree)
        XCTAssertFalse(model.startsOnAppearing(entersProtectedFolders: false))
    }
}

@MainActor
final class DiskMapWiringTests: XCTestCase {
    func testTheSidebarCaseAndTheCleanerAgreeOnTheIdentifier() {
        XCTAssertEqual(ScanModule.diskMap.rawValue, DiskMapCleaner().id)
        XCTAssertEqual(ScanModule.diskMap.rawValue, DiskMapCleaner.moduleID)
    }

    func testTheFactoryBuildsTheMapAndPassesThePersonalFolderAnswerToIt() throws {
        let preferences = Preferences(defaults: InMemoryDefaults())

        let closed = try XCTUnwrap(
            CleanerModules.production(for: preferences).compactMap { $0 as? DiskMapCleaner }.first
        )
        XCTAssertFalse(closed.entersProtectedFolders)

        preferences.answerPersonalFolders(true)
        let open = try XCTUnwrap(
            CleanerModules.production(for: preferences).compactMap { $0 as? DiskMapCleaner }.first
        )
        XCTAssertTrue(open.entersProtectedFolders)
    }
}
