import Foundation

public enum FindingSubject: String, Sendable, Equatable {
    case macosSetting
    case macosReading
    case application
    case startupItem
    case note
}

public enum FindingStanding: String, Sendable, Equatable {
    case signed
    case unvouched
    case suspicious
    case withdrawn
    case notChecked
    case stated

    public var label: String? {
        switch self {
        case .signed: return L("security.standing.signed")
        case .unvouched: return L("security.standing.unvouched")
        case .suspicious: return L("security.standing.suspicious")
        case .withdrawn: return L("security.standing.withdrawn")
        case .notChecked: return L("security.standing.not_checked")
        case .stated: return nil
        }
    }

    public static func of(
        _ finding: ApplicationFinding,
        signature: ProgramSignature
    ) -> FindingStanding {
        if signature == .gated { return .notChecked }
        switch finding {
        case .unsigned, .anonymous, .signatureBroken, .contentsAltered,
             .contentsMissing, .unreadable:
            return .unvouched
        case .notarisationRevoked:
            return .withdrawn
        case .notarisationAbsent, .none:
            return .signed
        }
    }

    public static func of(
        _ signature: ProgramSignature,
        assessment: BehaviourAssessment = BehaviourAssessment(traits: [])
    ) -> FindingStanding {
        if assessment.isSuspicious { return .suspicious }
        switch signature {
        case .apple, .identified: return .signed
        case .gated: return .notChecked
        case .adHoc, .unsigned, .script, .broken, .missing, .unreadable: return .unvouched
        }
    }
}

public struct Finding: Sendable, Equatable {
    public let subject: FindingSubject
    public let standing: FindingStanding

    public init(subject: FindingSubject, standing: FindingStanding) {
        self.subject = subject
        self.standing = standing
    }
}
