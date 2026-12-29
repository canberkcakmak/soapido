import Foundation
import Security

public struct ApplicationBundle: Sendable, Equatable {
    public let url: URL
    public let name: String
    public let bundleID: String?
    public let nestedIDs: [String]
    public let appGroups: [String]
    public let teamIdentifier: String?

    public init(
        url: URL,
        name: String,
        bundleID: String?,
        nestedIDs: [String] = [],
        appGroups: [String] = [],
        teamIdentifier: String? = nil
    ) {
        self.url = url
        self.name = name
        self.bundleID = bundleID
        self.nestedIDs = nestedIDs
        self.appGroups = appGroups
        self.teamIdentifier = teamIdentifier
    }

    public var identifiers: [String] {
        guard let bundleID else { return nestedIDs }
        return [bundleID] + nestedIDs.filter { $0 != bundleID }
    }

    public var vendorToken: String? {
        guard let bundleID else { return nil }
        let parts = bundleID.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        return NameToken.normalise(String(parts[1]))
    }

    public var productTokens: [String] {
        let full = NameToken.normalise(name)
        guard !full.isEmpty else { return [] }
        guard let vendorToken, full != vendorToken, full.hasPrefix(vendorToken) else { return [full] }
        let stripped = String(full.dropFirst(vendorToken.count))
        return stripped.isEmpty ? [full] : [full, stripped]
    }

    public func claims(identifier: String) -> Bool {
        identifiers.contains { identifier == $0 || identifier.hasPrefix($0 + ".") }
    }
}

public enum NameToken {
    public static func normalise(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    public static func isVersioned(_ candidate: String, of product: String) -> Bool {
        let normalised = normalise(candidate)
        guard normalised.hasPrefix(product), normalised != product else { return false }
        return normalised.dropFirst(product.count).allSatisfy { $0.isNumber }
    }
}

public enum ApplicationBundleReader {
    static let nestingPoints = [
        "Contents/Library",
        "Contents/Library/LoginItems",
        "Contents/Library/SystemExtensions",
        "Contents/Library/Automator",
        "Contents/Library/QuickLook",
        "Contents/XPCServices",
        "Contents/PlugIns",
        "Contents/Helpers",
        "Contents/Frameworks",
        "Contents/MacOS",
        "Contents/Resources",
    ]

    public static func read(_ url: URL, readsSignature: Bool = true) -> ApplicationBundle {
        let information = signingInformation(of: url, readsSignature: readsSignature)
        return ApplicationBundle(
            url: url,
            name: url.deletingPathExtension().lastPathComponent,
            bundleID: bundleIdentifier(of: url),
            nestedIDs: nestedIdentifiers(of: url),
            appGroups: information.groups,
            teamIdentifier: information.team
        )
    }

    public static func bundleIdentifier(of bundle: URL) -> String? {
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(
                  from: data,
                  options: [],
                  format: nil
              ) as? [String: Any],
              let identifier = object["CFBundleIdentifier"] as? String,
              !identifier.isEmpty
        else { return nil }
        return identifier
    }

    static func nestedIdentifiers(of bundle: URL) -> [String] {
        var found: Set<String> = []
        for point in nestingPoints {
            let directory = bundle.appendingPathComponent(point)
            guard let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for entry in entries {
                if let identifier = bundleIdentifier(of: entry) { found.insert(identifier) }
            }
        }
        return found.sorted()
    }

    static func signingInformation(
        of url: URL,
        readsSignature: Bool
    ) -> (team: String?, groups: [String]) {
        guard readsSignature, let code = ApplicationSignatureProbe.staticCode(at: url) else {
            return (nil, [])
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(
            code,
            SecCSFlags(rawValue: kSecCSSigningInformation | kSecCSRequirementInformation),
            &information
        ) == errSecSuccess, let values = information as? [String: Any] else { return (nil, []) }

        let team = (values[kSecCodeInfoTeamIdentifier as String] as? String).flatMap {
            $0.isEmpty ? nil : $0
        }
        let entitlements = values[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let groups = entitlements?["com.apple.security.application-groups"] as? [String] ?? []
        return (team, groups.sorted())
    }
}
