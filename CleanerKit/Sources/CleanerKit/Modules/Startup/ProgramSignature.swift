import Foundation
import Security

public enum ProgramSignature: Sendable, Equatable {
    case apple
    case identified(name: String)
    case adHoc
    case unsigned
    case script
    case broken(status: Int32)
    case missing
    case unreadable(status: Int32)
    case gated

    public var label: String {
        switch self {
        case .apple: return L("startup.signature.apple")
        case .identified(let name): return name
        case .adHoc: return L("startup.signature.ad_hoc")
        case .unsigned: return L("startup.signature.unsigned")
        case .script: return L("startup.signature.script")
        case .broken: return L("startup.signature.broken")
        case .missing: return L("startup.signature.missing")
        case .unreadable: return L("startup.signature.unreadable")
        case .gated: return L("startup.signature.gated")
        }
    }

    public var isUnvouched: Bool {
        switch self {
        case .apple, .identified, .gated: return false
        case .adHoc, .unsigned, .script, .broken, .missing, .unreadable: return true
        }
    }
}

public enum ProgramSignatureProbe {
    static let interpreters: Set<String> = [
        "/bin/sh", "/bin/bash", "/bin/zsh", "/bin/ksh", "/bin/csh", "/bin/tcsh",
        "/usr/bin/env", "/usr/bin/python3", "/usr/bin/perl", "/usr/bin/ruby",
        "/usr/bin/osascript", "/usr/bin/swift", "/usr/bin/php",
    ]

    public static func subject(of command: [String]) -> String? {
        guard let first = command.first else { return nil }
        for element in command
        where !interpreters.contains(element)
            && element.hasPrefix("/")
            && FileManager.default.fileExists(atPath: element) {
            return element
        }
        return first
    }

    /// Basic validation only: checking every resource of a bundle is about ten times slower.
    public static func signature(of url: URL) -> ProgramSignature {
        guard !PrivacyGate.isGated(url) else { return .gated }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }

        var code: SecStaticCode?
        let created = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard created == errSecSuccess, let code else { return .unreadable(status: created) }

        let validity = SecStaticCodeCheckValidity(
            code,
            SecCSFlags(rawValue: kSecCSBasicValidateOnly),
            nil
        )
        switch validity {
        case errSecSuccess:
            break
        case errSecCSUnsigned:
            return isScript(url) ? .script : .unsigned
        default:
            return .broken(status: validity)
        }

        if matchesAppleAnchor(code) { return .apple }

        var information: CFDictionary?
        let read = SecCodeCopySigningInformation(
            code,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &information
        )
        guard read == errSecSuccess,
              let values = information as? [String: Any],
              let chain = values[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = chain.first,
              let summary = SecCertificateCopySubjectSummary(leaf) as String?
        else { return .adHoc }
        return .identified(name: summary)
    }

    private static func matchesAppleAnchor(_ code: SecStaticCode) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement)
            == errSecSuccess, let requirement
        else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static func isScript(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 2) else { return false }
        return Array(head) == Array("#!".utf8)
    }
}
