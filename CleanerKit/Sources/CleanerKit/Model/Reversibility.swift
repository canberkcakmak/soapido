import Foundation

public enum Reversibility: String, Sendable {
    case full
    case trash
    case none
    case propagatesToCloud

    public var label: String {
        switch self {
        case .full: return L("reversibility.full")
        case .trash: return L("reversibility.trash")
        case .none: return L("reversibility.none")
        case .propagatesToCloud: return L("reversibility.cloud")
        }
    }
}
