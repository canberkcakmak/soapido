import Foundation
import ServiceManagement

public enum LegacyStatus {
    public static func registration(of url: URL) -> LegacyRegistration {
        switch SMAppService.statusForLegacyPlist(at: url) {
        case .enabled: return .registered
        case .notFound: return .unregistered
        case .notRegistered: return .notAJob
        case .requiresApproval: return .requiresApproval
        @unknown default: return .unknown
        }
    }
}
