import CryptoKit
import Darwin
import Foundation

public struct ExtendedAttributeSignature: Sendable, Equatable {
    /// Sorted: `listxattr` does not promise an order.
    public let names: [String]
    public let digest: Data
    public var isEmpty: Bool { names.isEmpty }
    public var hasResourceFork: Bool { names.contains("com.apple.ResourceFork") }
}

public enum ExtendedAttributes {
    /// Read without following symbolic links: a link carries its own attributes.
    public static func signature(of url: URL) -> ExtendedAttributeSignature {
        let path = url.path
        var names = list(at: path)
        names.sort()

        var hasher = SHA256()
        for name in names {
            hasher.update(data: Data(name.utf8))
            if let value = value(named: name, at: path) { hasher.update(data: value) }
        }
        return ExtendedAttributeSignature(names: names, digest: Data(hasher.finalize()))
    }

    private static func list(at path: String) -> [String] {
        let length = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: length)
        let written = listxattr(path, &buffer, length, XATTR_NOFOLLOW)
        guard written > 0 else { return [] }

        var names: [String] = []
        var start = 0
        for index in 0..<written where buffer[index] == 0 {
            if index > start {
                let bytes = buffer[start..<index].map { UInt8(bitPattern: $0) }
                if let name = String(bytes: bytes, encoding: .utf8) { names.append(name) }
            }
            start = index + 1
        }
        return names
    }

    private static func value(named name: String, at path: String) -> Data? {
        let length = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        let written = getxattr(path, name, &buffer, length, 0, XATTR_NOFOLLOW)
        guard written > 0 else { return nil }
        return Data(buffer[0..<written])
    }
}
