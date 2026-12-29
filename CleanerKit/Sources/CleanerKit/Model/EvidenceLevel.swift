import Foundation

public enum EvidenceLevel: Int, Sendable, Comparable {
    case nameOnly = 0
    case weak = 1
    case strong = 2
    case certain = 3

    public static func < (lhs: EvidenceLevel, rhs: EvidenceLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .nameOnly: return L("evidence.name_only")
        case .weak: return L("evidence.weak")
        case .strong: return L("evidence.strong")
        case .certain: return L("evidence.certain")
        }
    }
}
