import Foundation

public enum RemovalPreference: String, Sendable, CaseIterable {
    case trash
    case permanent

    public var method: RemovalMethod {
        switch self {
        case .trash: return .trash
        case .permanent: return .permanent
        }
    }

    public var reversibility: Reversibility {
        switch self {
        case .trash: return .trash
        case .permanent: return .none
        }
    }

    public var label: String {
        switch self {
        case .trash: return L("removal.trash")
        case .permanent: return L("removal.permanent")
        }
    }
}
