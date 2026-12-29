import Foundation

public struct DownloadProvenance: Sendable, Equatable {
    public let agent: String?
    public let arrivedAt: Date?
    public let addresses: [String]
    public let isQuarantined: Bool
    public let isFromAppStore: Bool

    public init(
        agent: String?,
        arrivedAt: Date?,
        addresses: [String],
        isQuarantined: Bool,
        isFromAppStore: Bool
    ) {
        self.agent = agent
        self.arrivedAt = arrivedAt
        self.addresses = addresses
        self.isQuarantined = isQuarantined
        self.isFromAppStore = isFromAppStore
    }

    public static let unrecorded = DownloadProvenance(
        agent: nil,
        arrivedAt: nil,
        addresses: [],
        isQuarantined: false,
        isFromAppStore: false
    )
}

public enum ProvenanceReader {
    static let quarantineAttribute = "com.apple.quarantine"
    static let whereFromsAttribute = "com.apple.metadata:kMDItemWhereFroms"
    static let appStoreReceipt = "Contents/_MASReceipt/receipt"

    public static func read(_ url: URL) -> DownloadProvenance {
        let quarantine = attribute(quarantineAttribute, of: url)
            .flatMap { String(data: $0, encoding: .utf8) }
        let record = quarantine.map(parseQuarantine) ?? (agent: nil, arrivedAt: nil)
        return DownloadProvenance(
            agent: record.agent,
            arrivedAt: record.arrivedAt,
            addresses: attribute(whereFromsAttribute, of: url).map(parseWhereFroms) ?? [],
            isQuarantined: quarantine != nil,
            isFromAppStore: FileManager.default.fileExists(
                atPath: url.appendingPathComponent(appStoreReceipt).path
            )
        )
    }

    /// `flags;hex-seconds;agent;event-uuid`; every field can be missing.
    static func parseQuarantine(_ value: String) -> (agent: String?, arrivedAt: Date?) {
        let fields = value.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        let agent = fields.count > 2 ? fields[2].trimmingCharacters(in: .whitespaces) : ""
        let seconds = fields.count > 1 ? UInt32(fields[1], radix: 16) : nil
        return (
            agent.isEmpty ? nil : agent,
            seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    static func parseWhereFroms(_ data: Data) -> [String] {
        guard let parsed = try? PropertyListSerialization.propertyList(
            from: data,
            options: [],
            format: nil
        ) else { return [] }
        if let addresses = parsed as? [String] {
            return addresses.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        if let single = parsed as? String, !single.isEmpty { return [single] }
        return []
    }

    static func attribute(_ name: String, of url: URL) -> Data? {
        let path = url.path
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let read = getxattr(path, name, &buffer, size, 0, XATTR_NOFOLLOW)
        // The attribute can change between the two calls and come back short.
        guard read == size else { return nil }
        return Data(buffer)
    }
}
