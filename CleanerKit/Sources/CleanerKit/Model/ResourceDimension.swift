import Foundation

public enum ResourceDimension: String, Sendable, CaseIterable {
    case disk
    case memory
    case startup
    case security

    public var measuresBytes: Bool {
        switch self {
        case .disk, .memory: return true
        case .startup, .security: return false
        }
    }

    public var label: String {
        switch self {
        case .disk: return L("dimension.disk")
        case .memory: return L("dimension.memory")
        case .startup: return L("dimension.startup")
        case .security: return L("dimension.security")
        }
    }
}
