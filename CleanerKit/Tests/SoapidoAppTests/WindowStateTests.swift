import XCTest
@testable import SoapidoApp

@MainActor
final class WindowStateTests: XCTestCase {
    func testAFreshInstallOpensOnTheOverview() {
        let state = WindowState(defaults: InMemoryDefaults())

        XCTAssertEqual(state.sidebarSelection, .overview)
    }

    func testTheSelectionSurvivesIntoTheNextLaunch() {
        let store = InMemoryDefaults.Store()
        WindowState(defaults: InMemoryDefaults(store: store)).sidebarSelection = .tab(.cleanup)

        let restored = WindowState(defaults: InMemoryDefaults(store: store))

        XCTAssertEqual(restored.sidebarSelection, .tab(.cleanup))
    }

    func testOpeningAModuleGoesToItsTabAndBringsItForward() {
        let state = WindowState(defaults: InMemoryDefaults())

        state.open(moduleID: ScanModule.startup.id, groupID: "startup.group.session")

        XCTAssertEqual(state.sidebarSelection, .tab(.applications))
        XCTAssertEqual(state.paneModuleID(in: .applications), ScanModule.startup.id)
        XCTAssertEqual(state.focus, ScreenFocus(moduleID: ScanModule.startup.id, groupID: "startup.group.session"))
    }

    func testShowingAScreenAsksForItsTop() {
        let state = WindowState(defaults: InMemoryDefaults())

        state.show(.screen(.access))

        XCTAssertEqual(state.sidebarSelection, .access)
        XCTAssertEqual(state.focus, .top)
    }

    func testFocusAnchorsNameTheTopAModuleOrOneOfItsGroups() {
        XCTAssertEqual(ScreenFocus.top.anchor, "top")
        XCTAssertEqual(ScreenFocus(moduleID: "memory").anchor, "memory")
        XCTAssertEqual(ScreenFocus(moduleID: "devServers", groupID: "server.forgotten").anchor, "devServers/server.forgotten")
    }

    func testATabShowsItsFirstModuleUntilAnotherIsPicked() {
        let state = WindowState(defaults: InMemoryDefaults())

        XCTAssertEqual(state.paneModuleID(in: .applications), ScanModule.uninstaller.id)
        XCTAssertNil(state.paneModuleID(in: .overview))
    }
}
