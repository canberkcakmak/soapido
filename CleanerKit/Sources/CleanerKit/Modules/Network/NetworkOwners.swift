import Darwin
import Foundation

public struct NetworkOwners: Sendable {
    public enum Owner: Hashable, Sendable {
        case organization(asn: UInt32, registered: String)
        case localNetwork
        case unknown
    }

    private struct V4Range: Sendable {
        let start: UInt32
        let owner: UInt32
    }

    private struct V6Range: Sendable {
        let high: UInt64
        let low: UInt64
        let owner: UInt32
    }

    private struct Registration: Sendable {
        let asn: UInt32
        let name: String
    }

    enum TableError: Error {
        case malformed
    }

    private static let unrouted = UInt32.max

    private let v4: [V4Range]
    private let v6: [V6Range]
    private let registrations: [Registration]

    public static func loadShipped() -> NetworkOwners? {
        guard let url = localizationBundle.url(forResource: "network-owners", withExtension: "bin") else {
            CleanerLog.app.error("network-owners.bin is missing from the resource bundle")
            return nil
        }
        do {
            return try NetworkOwners(compressed: Data(contentsOf: url))
        } catch {
            CleanerLog.app.error("network-owners.bin could not be read: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    init(compressed: Data) throws {
        let table = try (compressed as NSData).decompressed(using: .zlib) as Data
        (v4, v6, registrations) = try table.withUnsafeBytes { raw in
            var reader = TableReader(raw: raw)
            guard try reader.uint32() == 0x324F_4E53 else { throw TableError.malformed }
            let v4Count = Int(try reader.uint32())
            let v6Count = Int(try reader.uint32())
            let ownerCount = Int(try reader.uint32())

            var v4: [V4Range] = []
            v4.reserveCapacity(v4Count)
            for _ in 0..<v4Count {
                v4.append(V4Range(start: try reader.uint32(), owner: try reader.uint32()))
            }
            var v6: [V6Range] = []
            v6.reserveCapacity(v6Count)
            for _ in 0..<v6Count {
                v6.append(V6Range(high: try reader.bigEndian64(), low: try reader.bigEndian64(), owner: try reader.uint32()))
            }
            var registrations: [Registration] = []
            registrations.reserveCapacity(ownerCount)
            for _ in 0..<ownerCount {
                let asn = try reader.uint32()
                registrations.append(Registration(asn: asn, name: try reader.string(length: Int(try reader.uint16()))))
            }
            return (v4, v6, registrations)
        }
    }

    public func owner(of address: String) -> Owner {
        let bare = address.split(separator: "%").first.map(String.init) ?? address
        var v4Address = in_addr()
        if inet_pton(AF_INET, bare, &v4Address) == 1 {
            return owner(v4: UInt32(bigEndian: v4Address.s_addr))
        }
        var v6Address = in6_addr()
        if inet_pton(AF_INET6, bare, &v6Address) == 1 {
            let bytes = withUnsafeBytes(of: v6Address) { Array($0) }
            if let mapped = Self.mappedV4(bytes) { return owner(v4: mapped) }
            if Self.isLocal(v6: bytes) { return .localNetwork }
            let high = bytes[0..<8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let low = bytes[8..<16].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let index = Self.lastIndex(count: v6.count) { (v6[$0].high, v6[$0].low) <= (high, low) }
            return owner(at: index.map { v6[$0].owner })
        }
        return .unknown
    }

    private func owner(v4 value: UInt32) -> Owner {
        if Self.isLocal(v4: value) { return .localNetwork }
        return owner(at: Self.lastIndex(count: v4.count) { v4[$0].start <= value }.map { v4[$0].owner })
    }

    private func owner(at index: UInt32?) -> Owner {
        guard let index, index != Self.unrouted, Int(index) < registrations.count else { return .unknown }
        let registration = registrations[Int(index)]
        return .organization(asn: registration.asn, registered: registration.name)
    }

    private static func mappedV4(_ bytes: [UInt8]) -> UInt32? {
        guard bytes[0..<10].allSatisfy({ $0 == 0 }), bytes[10] == 0xFF, bytes[11] == 0xFF else { return nil }
        return bytes[12..<16].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
    }

    private static func lastIndex(count: Int, startsAtOrBefore: (Int) -> Bool) -> Int? {
        var low = 0
        var high = count - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            if startsAtOrBefore(middle) {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found
    }

    static func isLocal(v4 value: UInt32) -> Bool {
        let first = value >> 24
        let second = (value >> 16) & 0xFF
        return first == 0 || first == 10 || first == 127 || first >= 224
            || (first == 100 && (64...127).contains(second))
            || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168) || (first == 169 && second == 254)
    }

    static func isLocal(v6 bytes: [UInt8]) -> Bool {
        let loopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
        return loopback || bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80) || bytes[0] == 0xFF
    }
}

private struct TableReader {
    let raw: UnsafeRawBufferPointer
    private var offset = 0

    init(raw: UnsafeRawBufferPointer) {
        self.raw = raw
    }

    private mutating func advance(_ count: Int) throws -> Int {
        guard offset + count <= raw.count else { throw NetworkOwners.TableError.malformed }
        defer { offset += count }
        return offset
    }

    mutating func uint32() throws -> UInt32 {
        UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: try advance(4), as: UInt32.self))
    }

    mutating func uint16() throws -> UInt16 {
        UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: try advance(2), as: UInt16.self))
    }

    mutating func bigEndian64() throws -> UInt64 {
        UInt64(bigEndian: raw.loadUnaligned(fromByteOffset: try advance(8), as: UInt64.self))
    }

    mutating func string(length: Int) throws -> String {
        let start = try advance(length)
        return String(decoding: UnsafeRawBufferPointer(rebasing: raw[start..<(start + length)]), as: UTF8.self)
    }
}

extension NetworkOwners {
    private static let brands: [String: [UInt32]] = [
        "Anthropic": [399358],
        "Google": [15169, 396982, 19527, 16550, 36492, 139070, 139190],
        "YouTube": [36040, 43515],
        "Apple": [714, 6185],
        "Microsoft": [8075, 8068, 8069, 8070, 12076, 3598, 5761, 6584, 35106, 45139],
        "Amazon": [16509, 14618, 7224],
        "Cloudflare": [13335, 14789, 202623, 203898, 394536, 395747],
        "Akamai": [20940, 16625, 12222, 21342, 17204, 24319],
        "Fastly": [54113, 394192],
        "Meta": [32934, 54115, 63293],
        "GitHub": [36459],
        "Adobe": [14365, 1313, 44786, 58664],
        "DigitalOcean": [14061, 393406],
        "Hetzner": [24940, 212317, 213230, 215859],
        "OVH": [16276, 35540],
        "Türk Telekom": [9121, 47331],
        "Turkcell": [16135],
        "Vodafone": [15897],
        "Oracle": [31898, 1215, 1217],
        "Zoom": [30103],
        "Dropbox": [19679],
        "Netflix": [40027],
        "X": [13414, 35995, 63179],
        "ByteDance": [396986],
        "Tencent": [132203, 45090, 133478],
        "Alibaba": [45102, 37963, 203513],
    ]

    private static let brandByNumber: [UInt32: String] = Dictionary(
        brands.flatMap { name, numbers in numbers.map { ($0, name) } },
        uniquingKeysWith: { first, _ in first }
    )

    public static func displayName(asn: UInt32, registered: String) -> String {
        if let brand = brandByNumber[asn] { return brand }
        let words = registered.split(separator: " ", maxSplits: 1)
        return words.count == 2 ? String(words[1]) : registered
    }
}
