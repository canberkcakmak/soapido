import Foundation

struct ScreenFocus: Equatable {
    var moduleID: String?
    var groupID: String?

    static let top = ScreenFocus()

    var anchor: String {
        guard let moduleID else { return "top" }
        guard let groupID else { return moduleID }
        return moduleID + "/" + groupID
    }
}

enum WindowDestination: Equatable {
    case screen(SidebarSelection)
    case module(String, groupID: String? = nil)
}

@MainActor
@Observable
final class WindowState {
    var sidebarSelection: SidebarSelection {
        didSet { defaults.set(sidebarSelection.rawValue, forKey: DefaultsKey.sidebarSelection) }
    }

    var paneModuleIDs: [AppTab: String] = [:]

    var focus: ScreenFocus?

    var isReportPresented = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.sidebarSelection = defaults.string(forKey: DefaultsKey.sidebarSelection)
            .flatMap(SidebarSelection.init(rawValue:)) ?? .overview
    }

    func paneModuleID(in tab: AppTab) -> String? {
        paneModuleIDs[tab] ?? tab.moduleIDs.first
    }

    func open(moduleID: String, groupID: String? = nil) {
        let tab = AppTab.tab(of: moduleID)
        paneModuleIDs[tab] = moduleID
        sidebarSelection = .tab(tab)
        focus = ScreenFocus(moduleID: moduleID, groupID: groupID)
    }

    func show(_ destination: WindowDestination) {
        switch destination {
        case .screen(let selection):
            sidebarSelection = selection
            focus = .top
        case .module(let moduleID, let groupID):
            open(moduleID: moduleID, groupID: groupID)
        }
    }

    func presentReport() {
        isReportPresented = true
        MainWindowPresenter.shared.show()
    }
}

private enum DefaultsKey {
    static let sidebarSelection = "window.sidebarSelection"
}
