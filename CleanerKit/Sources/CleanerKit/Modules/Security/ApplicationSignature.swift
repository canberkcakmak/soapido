import Foundation
import Security

public enum Notarisation: Sendable, Equatable {
    case notarised
    case absent
    case revoked
    case notApplicable
    case unconfirmed(status: Int32)

    public var label: String {
        switch self {
        case .notarised: return L("security.notarisation.notarised")
        case .absent: return L("security.notarisation.absent")
        case .revoked: return L("security.notarisation.revoked")
        case .notApplicable: return L("security.notarisation.not_applicable")
        case .unconfirmed(let status): return L("security.notarisation.unconfirmed", String(status))
        }
    }
}

public struct ApplicationSignature: Sendable, Equatable {
    public let signature: ProgramSignature
    public let teamIdentifier: String?
    public let notarisation: Notarisation

    public init(
        signature: ProgramSignature,
        teamIdentifier: String?,
        notarisation: Notarisation
    ) {
        self.signature = signature
        self.teamIdentifier = teamIdentifier
        self.notarisation = notarisation
    }

    /// The status when it concerns the sealed files, not the signature itself.
    public var sealStatus: Int32? {
        guard case .unconfirmed(let status) = notarisation,
              SecurityCatalogue.isSealStatus(status)
        else { return nil }
        return status
    }
}

public enum ApplicationSignatureProbe {
    static let noNetworkAccess: UInt32 = 1 << 29

    public static func read(_ url: URL, isFromAppStore: Bool) -> ApplicationSignature {
        let signature = ProgramSignatureProbe.signature(of: url)
        guard let code = staticCode(at: url) else {
            return ApplicationSignature(
                signature: signature,
                teamIdentifier: nil,
                notarisation: .notApplicable
            )
        }
        return ApplicationSignature(
            signature: signature,
            teamIdentifier: teamIdentifier(of: code),
            notarisation: notarisation(of: code, signature: signature, isFromAppStore: isFromAppStore)
        )
    }

    static func staticCode(at url: URL) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    static func teamIdentifier(of code: SecStaticCode) -> String? {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            code,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &information
        ) == errSecSuccess,
            let values = information as? [String: Any],
            let team = values[kSecCodeInfoTeamIdentifier as String] as? String,
            !team.isEmpty
        else { return nil }
        return team
    }

    static func notarisation(
        of code: SecStaticCode,
        signature: ProgramSignature,
        isFromAppStore: Bool
    ) -> Notarisation {
        if isFromAppStore || signature == .apple { return .notApplicable }
        switch signature {
        case .unsigned, .script, .missing, .broken, .unreadable, .gated: return .notApplicable
        case .apple, .adHoc, .identified: break
        }
        guard let requirement = notarisedRequirement else {
            return .unconfirmed(status: errSecCSReqInvalid)
        }

        let status = SecStaticCodeCheckValidity(
            code,
            SecCSFlags(rawValue: noNetworkAccess),
            requirement
        )
        switch status {
        case errSecSuccess: return .notarised
        case errSecCSReqFailed: return .absent
        case errSecCSRevokedNotarization: return .revoked
        default: return .unconfirmed(status: status)
        }
    }

    private static var notarisedRequirement: SecRequirement? {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(
            SecurityCatalogue.notarisedRequirement as CFString,
            [],
            &requirement
        ) == errSecSuccess else { return nil }
        return requirement
    }
}
