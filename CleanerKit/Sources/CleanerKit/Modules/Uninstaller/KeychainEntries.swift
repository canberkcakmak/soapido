import Foundation
import Security

public struct KeychainEntry: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case generic
        case internet
    }

    public let kind: Kind
    public let service: String
    public let account: String
    public let label: String

    public init(kind: Kind, service: String, account: String, label: String) {
        self.kind = kind
        self.service = service
        self.account = account
        self.label = label
    }

    public var subject: String {
        let name = service.isEmpty ? label : service
        guard !account.isEmpty else { return name }
        return name + " · " + account
    }
}

/// Lists keychain entries whose text names an application.
public struct KeychainInventory: Sendable {
    private let read: @Sendable () -> [KeychainEntry]

    public init(read: @escaping @Sendable () -> [KeychainEntry] = KeychainInventory.live) {
        self.read = read
    }

    public func entries(naming application: ApplicationBundle) -> [KeychainEntry] {
        let identifiers = application.identifiers.map { $0.lowercased() }
        let products = application.productTokens.filter { $0.count >= Self.shortestName }
        guard !identifiers.isEmpty || !products.isEmpty else { return [] }

        return read().filter { entry in
            let text = (entry.service + " " + entry.account + " " + entry.label).lowercased()
            if identifiers.contains(where: text.contains) { return true }
            let condensed = NameToken.normalise(text)
            return products.contains(where: condensed.contains)
        }
    }

    static let shortestName = 4

    public static let live: @Sendable () -> [KeychainEntry] = {
        items(ofClass: kSecClassGenericPassword, kind: .generic)
            + items(ofClass: kSecClassInternetPassword, kind: .internet)
    }

    private static func items(ofClass itemClass: CFString, kind: KeychainEntry.Kind) -> [KeychainEntry] {
        let query: [CFString: Any] = [
            kSecClass: itemClass,
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let entries = result as? [[String: Any]]
        else { return [] }

        return entries.map { attributes in
            KeychainEntry(
                kind: kind,
                service: attributes[kSecAttrService as String] as? String
                    ?? attributes[kSecAttrServer as String] as? String
                    ?? "",
                account: attributes[kSecAttrAccount as String] as? String ?? "",
                label: attributes[kSecAttrLabel as String] as? String ?? ""
            )
        }
    }
}
