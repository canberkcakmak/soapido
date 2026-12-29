import Foundation

public enum RiskTier: String, Sendable, CaseIterable {
    case on
    case off
    case locked
    case info

    public var requiresWarning: Bool {
        self == .locked || self == .off
    }

    public var isSelectable: Bool {
        self != .info
    }

    public var label: String {
        switch self {
        case .on: return L("risk.on")
        case .off: return L("risk.off")
        case .locked: return L("risk.locked")
        case .info: return L("risk.info")
        }
    }
}
