import Foundation
import Security

public enum CodeSignatureStatus: Sendable, Equatable {
    case signed
    case unsigned
    case undetermined
}

public enum CodeSignatureProbe {
    public static func status(of bundleURL: URL = Bundle.main.bundleURL) -> CodeSignatureStatus {
        var staticCode: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(bundleURL as CFURL, [], &staticCode)
        guard created == errSecSuccess, let staticCode else { return .undetermined }

        switch SecStaticCodeCheckValidity(staticCode, [], nil) {
        case errSecSuccess: return .signed
        case errSecCSUnsigned: return .unsigned
        default: return .undetermined
        }
    }
}
