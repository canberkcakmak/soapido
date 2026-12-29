import Darwin
import Foundation

public enum LaunchdDomain: String, Sendable, Equatable, CaseIterable {
    case gui
    case system

    public var requiresAdministrator: Bool { self == .system }

    public func target(userID: uid_t) -> String {
        switch self {
        case .gui: return "gui/\(userID)"
        case .system: return "system"
        }
    }
}
