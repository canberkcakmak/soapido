import Foundation
import Security

@objc(SoapidoPrivilegedHelping)
public protocol PrivilegedHelping {
    func purgeMemory(reply: @escaping (Int32) -> Void)
}

public enum PrivilegedHelperIdentity {
    public static let appIdentifier = "com.canberkcakmak.soapido"
    public static let label = "com.canberkcakmak.soapido.helper"
    public static let machServiceName = label
    public static let plistName = "\(label).plist"

    public static func clientRequirement(team: String) -> String {
        requirement(identifier: appIdentifier, team: team)
    }

    public static func helperRequirement(team: String) -> String {
        requirement(identifier: label, team: team)
    }

    private static func requirement(identifier: String, team: String) -> String {
        "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    public static func signingTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess,
              let dictionary = information as? [String: Any]
        else { return nil }
        let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        return team?.isEmpty == false ? team : nil
    }
}
