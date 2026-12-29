import Foundation

enum SidebarSelection: Hashable, RawRepresentable {
    case tab(AppTab)
    case history
    case access

    static let overview = SidebarSelection.tab(.overview)

    private static let tabPrefix = "tab:"
    private static let historyRawValue = "history"
    private static let accessRawValue = "access"

    var rawValue: String {
        switch self {
        case .tab(let tab): return Self.tabPrefix + tab.rawValue
        case .history: return Self.historyRawValue
        case .access: return Self.accessRawValue
        }
    }

    init?(rawValue: String) {
        switch rawValue {
        case Self.historyRawValue: self = .history
        case Self.accessRawValue: self = .access
        default:
            guard rawValue.hasPrefix(Self.tabPrefix),
                  let tab = AppTab(rawValue: String(rawValue.dropFirst(Self.tabPrefix.count)))
            else { return nil }
            self = .tab(tab)
        }
    }
}
